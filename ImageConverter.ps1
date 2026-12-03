# MediaForge 2.4.2 | Image converter (loaded by MediaForge.ps1).
# Shares the application's local path validation, process launcher and WPF theme.

# 01 | State and supported raster formats
$script:ImageConvertQueue = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
$script:ImageConvertBatch = $null
$script:ImageConvertJob = $null
$script:ImageConvertCurrent = $null
$script:ImageConvertStage = $null
$script:ImageConvertCancelled = $false
$script:ImageConvertTimeout = $false
$script:ImageConvertCoders = @{ '.jpg'='JPEG'; '.jpeg'='JPEG'; '.png'='PNG'; '.webp'='WEBP'; '.bmp'='BMP'; '.tif'='TIFF'; '.tiff'='TIFF' }
$script:ImageConvertTools = @{ ImageMagick=(Join-Path $script:Root 'tools\imagemagick\magick.exe'); CaesiumCLT=(Join-Path $script:Root 'tools\caesium\caesiumclt.exe') }
$script:IC = @{}
foreach ($name in @('Engine','Format','Quality','Edge','IconSize','Metadata','Output','Browse','Add','Remove','Clear','Files','Count','Empty','Status','Progress','Start','Cancel','Open')) {
    $script:IC[$name] = $script:Window.FindName("IC$name")
}
$script:IC.Files.ItemsSource = $script:ImageConvertQueue
foreach ($engine in @('ImageMagick','CaesiumCLT')) {
    if (Test-Path -LiteralPath $script:ImageConvertTools[$engine] -PathType Leaf) { [void]$script:IC.Engine.Items.Add($engine) }
}
foreach ($format in @('JPG','PNG','WebP','TIFF','BMP','ICO')) {
    $choice = New-Object Windows.Controls.ComboBoxItem
    $choice.Content = $format
    [Windows.Controls.ToolTipService]::SetShowOnDisabled($choice,$true)
    [void]$script:IC.Format.Items.Add($choice)
}
foreach ($q in @(100,95,90,85,80,75,60,40,20,1)) { [void]$script:IC.Quality.Items.Add($q) }
foreach ($edge in @('Original','256','512','1024','1920','2560','3840')) { [void]$script:IC.Edge.Items.Add($edge) }
foreach ($size in @('Multi-resolution','16','32','48','64','128','256')) { [void]$script:IC.IconSize.Items.Add($size) }
$script:IC.Quality.SelectedItem = 100
$script:IC.Edge.SelectedIndex = 0
$script:IC.IconSize.SelectedIndex = 0
$script:IC.Output.Text = [Environment]::GetFolderPath('MyDocuments')
$script:IC.Format.ToolTip = New-HelpTip 'Output format' 'ICO and BMP are available only with ImageMagick.'
$script:IC.IconSize.ToolTip = New-HelpTip 'Icon size' 'Multi-resolution includes 16, 32, 48, 64, 128 and 256 pixels in a single ICO file.'

# 02 | Engine-dependent settings and queue controls
function Update-ImageConvertEngineFormats {
    $engine = [string]$script:IC.Engine.SelectedItem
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
    Update-ImageConvertControls
}
function Update-ImageConvertControls {
    $engine = [string]$script:IC.Engine.SelectedItem
    $ico = $script:IC.Format.SelectedItem.Content -eq 'ICO'
    $idle = -not $script:ImageConvertBatch
    $script:IC.IconSize.IsEnabled = $idle -and $ico
    $script:IC.Edge.IsEnabled = $idle -and -not $ico
    $script:IC.Quality.IsEnabled = $idle -and $script:IC.Format.SelectedItem.Content -in @('JPG','WebP')
    $script:IC.Start.IsEnabled = $idle -and $script:ImageConvertQueue.Count -gt 0 -and [bool]$engine
    $script:IC.Remove.IsEnabled = $idle -and $script:IC.Files.SelectedItems.Count -gt 0
    $script:IC.Clear.IsEnabled = $idle -and $script:ImageConvertQueue.Count -gt 0
}
function Update-ImageConvertQueue {
    $script:IC.Count.Text = "$($script:ImageConvertQueue.Count) files"
    $script:IC.Empty.Visibility = if ($script:ImageConvertQueue.Count) { 'Collapsed' } else { 'Visible' }
    $script:IC.Files.Items.Refresh()
    Update-ImageConvertControls
}
function Add-ImageConvertFiles([string[]]$Paths) {
    if ($script:ImageConvertBatch) { return }
    $skipped = 0
    foreach ($path in $Paths) {
        try {
            $full = Get-LocalPath $path
            if (-not $script:ImageConvertCoders.ContainsKey([IO.Path]::GetExtension($full))) { throw 'Unsupported raster format.' }
            if ($full -in @($script:ImageConvertQueue | ForEach-Object Path)) { continue }
            $script:ImageConvertQueue.Add([pscustomobject]@{Path=$full;Name=[IO.Path]::GetFileName($full);Status='Queued';OutputPath=''})
        } catch { $skipped++ }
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
function Get-ImageConvertArguments($Settings,[string]$InputPath,[string]$Stage) {
    $ext = [IO.Path]::GetExtension($InputPath).ToLowerInvariant()
    $format = $Settings.Format.ToLowerInvariant()
    if ($Settings.Engine -eq 'ImageMagick') {
        $coder = $script:ImageConvertCoders[$ext]
        $argsList = @('-limit','time','300',"${coder}:${InputPath}[0]",'-auto-orient')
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
            $arguments = Get-ImageConvertArguments $settings $inputPath $script:ImageConvertStage
            $script:ImageConvertJob = Start-Engine $script:ImageConvertTools[$settings.Engine] $arguments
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
    $script:IC.Status.Text = "Finished: $done completed, $failed failed." + $(if ($script:ImageConvertCancelled) { ' Cancelled.' })
    $script:ImageConvertTimer.Stop()
    $script:ImageConvertBatch = $null; $script:ImageConvertCurrent = $null
    $script:IC.Progress.IsIndeterminate = $false; $script:IC.Progress.Value = 0
    Set-ImageConvertBusy $false; Update-ImageConvertQueue
    Show-MediaForgeCompletion -Owner $script:Window -Tool 'Image conversion' -Completed $done -Failed $failed -Cancelled $cancelled -OutputFolders $folder -Detail $detail
}
$script:ImageConvertTimer = New-Object Windows.Threading.DispatcherTimer
$script:ImageConvertTimer.Interval = [TimeSpan]::FromMilliseconds(200)
$script:ImageConvertTimer.Add_Tick({
    $job = $script:ImageConvertJob
    if (-not $job) { return }
    if (-not $job.Process.HasExited) {
        if (([DateTime]::UtcNow - $job.Started).TotalSeconds -ge 300) { $script:ImageConvertTimeout = $true }
        if ($script:ImageConvertTimeout -or $script:ImageConvertCancelled) { try { $job.Process.Kill() } catch {} }
        return
    }
    $item = $script:ImageConvertCurrent
    try {
        if ($script:ImageConvertCancelled) { $item.Status = 'Cancelled' }
        elseif ($script:ImageConvertTimeout) { throw 'Conversion timed out.' }
        elseif ($job.Process.ExitCode -ne 0) { throw 'Image engine could not convert this file.' }
        else {
            $settings = $script:ImageConvertBatch.Settings
            $format = $settings.Format.ToLowerInvariant()
            $acceptable = switch ($format) { 'jpg' { @('.jpg','.jpeg') } 'tiff' { @('.tif','.tiff') } default { ".$format" } }
            $files = @(Get-ChildItem -LiteralPath $script:ImageConvertStage -File | Where-Object { $_.Extension -in $acceptable -and $_.Length -gt 0 })
            if ($files.Count -ne 1) { throw 'Expected exactly one converted image.' }
            $src = Get-LocalPath $files[0].FullName
            $dest = Get-UniqueOutput $item.Path (Get-LocalPath $settings.Output -Directory) $format
            [IO.File]::Move($src,$dest)
            $item.OutputPath = $dest
            $item.Status = 'Completed'
        }
    } catch { $item.Status = 'Failed: ' + $_.Exception.Message }
    finally { $job.Process.Dispose(); $script:ImageConvertJob = $null; Clear-ImageConvertStage }
    $script:IC.Progress.Value = 100 * $script:ImageConvertBatch.Index / $script:ImageConvertBatch.Items.Count
    Update-ImageConvertQueue; Start-NextImageConversion
})

# 05 | UI handlers and validation
$script:IC.Engine.Add_SelectionChanged({ Update-ImageConvertEngineFormats })
$script:IC.Format.Add_SelectionChanged({ Update-ImageConvertControls })
$script:IC.Files.Add_SelectionChanged({ Update-ImageConvertControls })
$script:IC.Add.Add_Click({
    $dialog = New-Object Microsoft.Win32.OpenFileDialog
    $dialog.Multiselect = $true; $dialog.Filter = 'Images|*.jpg;*.jpeg;*.png;*.webp;*.bmp;*.tif;*.tiff'
    if ($dialog.ShowDialog($script:Window)) { Add-ImageConvertFiles $dialog.FileNames }
})
$script:IC.Remove.Add_Click({ foreach ($item in @($script:IC.Files.SelectedItems)) { [void]$script:ImageConvertQueue.Remove($item) }; Update-ImageConvertQueue })
$script:IC.Clear.Add_Click({ $script:ImageConvertQueue.Clear(); Update-ImageConvertQueue })
$script:IC.Browse.Add_Click({
    $dialog = New-Object Windows.Forms.FolderBrowserDialog
    try { if ($dialog.ShowDialog() -eq 'OK') { $script:IC.Output.Text = $dialog.SelectedPath } } finally { $dialog.Dispose() }
})
$script:IC.Open.Add_Click({ try { Start-Process -FilePath (Get-LocalPath $script:IC.Output.Text -Directory) } catch { $script:IC.Status.Text = $_.Exception.Message } })
$script:IC.Start.Add_Click({
    try {
        $settings = [pscustomobject]@{Engine=[string]$script:IC.Engine.SelectedItem;Format=[string]$script:IC.Format.SelectedItem.Content;Quality=[int]$script:IC.Quality.SelectedItem;Edge=[string]$script:IC.Edge.SelectedItem;IconSize=[string]$script:IC.IconSize.SelectedItem;Strip=[bool]$script:IC.Metadata.IsChecked;Output=(Get-LocalPath $script:IC.Output.Text -Directory)}
        if (-not $script:IC.Format.SelectedItem.IsEnabled -or -not $script:ImageConvertQueue.Count -or -not $settings.Engine) { throw 'Choose an available engine, format and input files.' }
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
$script:Window.Add_Closing({ param($sender,$e) if ($script:ImageConvertBatch) { $e.Cancel = $true; $script:IC.Status.Text = 'Cancel the active image conversion before closing.' } })
$script:IC.Engine.SelectedIndex = 0
$script:IC.Format.SelectedIndex = 0
Update-ImageConvertEngineFormats
Update-ImageConvertQueue
function Test-ImageConverterView {
    if ($script:IC.Quality.SelectedItem -ne 100) { throw 'Default image conversion quality failed.' }
    if ('CaesiumCLT' -in $script:IC.Engine.Items) {
        $script:IC.Engine.SelectedItem = 'CaesiumCLT'
        if ($script:IC.Format.Items[5].IsEnabled) { throw 'CaesiumCLT must not offer ICO.' }
        if ($script:IC.Format.Items[5].ToolTip.Content.Children[1].TextWrapping -ne 'Wrap') { throw 'ICO tooltip wrapping failed.' }
        $settings = [pscustomobject]@{Engine='CaesiumCLT';Format='PNG';Edge='Original';Strip=$false}
        $arguments = @(Get-ImageConvertArguments $settings 'C:\sample.jpg' 'C:\output')
        if ('--lossless' -notin $arguments -or '--format' -notin $arguments -or 'png' -notin $arguments) { throw 'CaesiumCLT conversion arguments failed.' }
    }
    if ('ImageMagick' -in $script:IC.Engine.Items) {
        $script:IC.Engine.SelectedItem = 'ImageMagick'; $script:IC.Format.SelectedIndex = 5
        if (-not $script:IC.IconSize.IsEnabled -or $script:IC.Edge.IsEnabled) { throw 'ICO size controls failed.' }
        $settings = [pscustomobject]@{Engine='ImageMagick';Format='ICO';IconSize='Multi-resolution';Strip=$false}
        if ('icon:auto-resize=256,128,64,48,32,16' -notin (Get-ImageConvertArguments $settings 'C:\sample.png' 'C:\output')) { throw 'Multi-resolution ICO arguments failed.' }
    }
    $script:IC.Format.SelectedIndex = 0
}
