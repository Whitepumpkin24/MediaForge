# Shared WPF completion dialog for all MediaForge tools.

function Get-CompletionLocalFolder([string]$Path) {
    try {
        if ($Path -notmatch '^[A-Za-z]:[\\/]') { return }
        $full = [IO.Path]::GetFullPath($Path)
        if ($full.Substring(2).Contains(':')) { return }
        $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($full))
        if ($drive.DriveType -notin @('Fixed','Removable','Ram')) { return }
        $item = Get-Item -LiteralPath $full -Force -ErrorAction Stop
        if (-not $item.PSIsContainer) { return }
        for ($cursor = $item; $null -ne $cursor; $cursor = $cursor.Parent) {
            if ($cursor.Attributes -band [IO.FileAttributes]::ReparsePoint) { return }
        }
        return $full
    } catch { return }
}

function Get-CompletionLocalFile([string]$Path) {
    try {
        if ($Path -notmatch '^[A-Za-z]:[\\/]') { return }
        $full = [IO.Path]::GetFullPath($Path)
        if ($full.Substring(2).Contains(':') -or -not (Get-CompletionLocalFolder ([IO.Path]::GetDirectoryName($full)))) { return }
        $item = Get-Item -LiteralPath $full -Force -ErrorAction Stop
        if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return }
        return $full
    } catch { return }
}

function Open-MediaForgeOutput([string]$Folder,[string]$File='') {
    $selected = Get-CompletionLocalFile $File
    if ($selected) {
        Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList ('/select,"' + $selected + '"') -ErrorAction Stop
        return
    }
    $local = Get-CompletionLocalFolder $Folder
    if (-not $local) { throw 'The output folder is unavailable.' }
    Start-Process -FilePath $local -ErrorAction Stop
}

function Show-MediaForgeCompletion {
    param($Owner,[string]$Tool,[int]$Completed,[int]$Failed=0,[int]$Cancelled=0,[string[]]$OutputFolders=@(),[string]$Detail='',[string]$OutputFile='',[switch]$ValidateUI)
    try {
        [xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Title="MediaForge - Results" Width="500" SizeToContent="Height" MaxHeight="640" ResizeMode="NoResize" WindowStartupLocation="CenterOwner" ShowInTaskbar="False" Background="#10151F" Foreground="#E6EAF2" FontFamily="Segoe UI" FontSize="13">
 <StackPanel Margin="24">
  <TextBlock Text="MEDIAFORGE" FontSize="11" FontWeight="Bold" Foreground="#38BDF8"/>
  <TextBlock x:Name="Heading" FontSize="25" FontWeight="SemiBold" TextWrapping="Wrap" Margin="0,7,0,4"/>
  <TextBlock x:Name="Subtitle" Foreground="#9AADC4" TextWrapping="Wrap" Margin="0,0,0,16"/>
  <Border Background="#172130" CornerRadius="10" Padding="14" Margin="0,0,0,12">
   <StackPanel>
    <UniformGrid Columns="3" Margin="0,0,0,10">
     <StackPanel><TextBlock x:Name="DoneCount" FontSize="25" FontWeight="SemiBold" Foreground="#6EE7B7"/><TextBlock Text="Completed" Foreground="#9AADC4"/></StackPanel>
     <StackPanel><TextBlock x:Name="FailedCount" FontSize="25" FontWeight="SemiBold" Foreground="#FCA5A5"/><TextBlock Text="Failed" Foreground="#9AADC4"/></StackPanel>
     <StackPanel><TextBlock x:Name="CancelCount" FontSize="25" FontWeight="SemiBold" Foreground="#FCD34D"/><TextBlock Text="Cancelled" Foreground="#9AADC4"/></StackPanel>
    </UniformGrid>
    <ScrollViewer x:Name="DetailScroll" MaxHeight="140" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"><TextBlock x:Name="Detail" TextWrapping="Wrap" Foreground="#E6EAF2"/></ScrollViewer>
   </StackPanel>
  </Border>
  <StackPanel x:Name="FolderPanel" Margin="0,0,0,12"><TextBlock x:Name="FolderLabel" Text="OUTPUT FOLDER" Foreground="#9AADC4" FontSize="10"/><ComboBox x:Name="Folders" HorizontalAlignment="Stretch" ToolTip="Select an output folder to open"/></StackPanel>
  <DockPanel LastChildFill="False"><Button x:Name="Open" DockPanel.Dock="Left" Content="Open output folder" Background="#0877B5"/><Button x:Name="Close" DockPanel.Dock="Right" Content="Close" Margin="0" IsCancel="True" IsDefault="True"/></DockPanel>
 </StackPanel>
</Window>
'@
        $dialog = [Windows.Markup.XamlReader]::Load((New-Object Xml.XmlNodeReader $xaml))
        $dialog.Resources.MergedDictionaries.Add($Owner.Resources)
        $dialog.Icon = $Owner.Icon
        $dialog.FindName('Heading').Text = if ($Cancelled) { "$Tool cancelled" } elseif ($Failed -and $Completed) { "$Tool finished with errors" } elseif ($Failed) { "$Tool failed" } else { "$Tool complete" }
        $dialog.FindName('Subtitle').Text = if ($Completed) { 'Your completed files are ready.' } else { 'No output files were completed.' }
        $dialog.FindName('DoneCount').Text = [string]$Completed
        $dialog.FindName('FailedCount').Text = [string]$Failed
        $dialog.FindName('CancelCount').Text = [string]$Cancelled
        $dialog.FindName('Detail').Text = $Detail
        if (-not $Detail) { $dialog.FindName('DetailScroll').Visibility = 'Collapsed' }
        $folders = $dialog.FindName('Folders')
        $singleFile = if ($Completed -eq 1 -and -not $Failed -and -not $Cancelled) { Get-CompletionLocalFile $OutputFile } else { $null }
        if ($singleFile) {
            $dialog.FindName('FolderLabel').Text = 'OUTPUT FILE'
            $folders.ToolTip = 'Show this file in its output folder'
            [void]$folders.Items.Add($singleFile)
        } else {
            foreach ($folder in @($OutputFolders | ForEach-Object { Get-CompletionLocalFolder $_ } | Select-Object -Unique)) { [void]$folders.Items.Add($folder) }
        }
        $folders.SelectedIndex = 0
        $open = $dialog.FindName('Open')
        if ($singleFile) { $open.Content = 'Show in folder' }
        $open.IsEnabled = $Completed -gt 0 -and $folders.Items.Count -gt 0
        if (-not $open.IsEnabled) { $dialog.FindName('FolderPanel').Visibility = 'Collapsed' }
        if ($ValidateUI) { [void]$open.ApplyTemplate(); [void]$dialog.FindName('Close').ApplyTemplate(); return }
        $dialog.Owner = $Owner
        $dialog.Add_SourceInitialized({
            param($sender,$eventArgs)
            try {
                $handle = (New-Object Windows.Interop.WindowInteropHelper $sender).Handle
                $dark=1; $caption=0x001F1510; $text=0x00F2EAE6
                if ([MediaForgeCaption]::DwmSetWindowAttribute($handle,20,[ref]$dark,4) -ne 0) { [void][MediaForgeCaption]::DwmSetWindowAttribute($handle,19,[ref]$dark,4) }
                [void][MediaForgeCaption]::DwmSetWindowAttribute($handle,35,[ref]$caption,4)
                [void][MediaForgeCaption]::DwmSetWindowAttribute($handle,36,[ref]$text,4)
            } catch {}
        })
        $open.Add_Click({ param($sender,$eventArgs) ([Windows.Window]::GetWindow($sender)).DialogResult = $true })
        if ($dialog.ShowDialog()) {
            if ($singleFile) { Open-MediaForgeOutput ([IO.Path]::GetDirectoryName($singleFile)) $singleFile }
            else { Open-MediaForgeOutput ([string]$folders.SelectedItem) }
        }
    } catch { Write-Warning ('Completion dialog: ' + $_.Exception.Message); if ($ValidateUI) { throw } }
}

Export-ModuleMember -Function Show-MediaForgeCompletion,Open-MediaForgeOutput
