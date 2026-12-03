# MediaForge 2.4.2

**Transform your media.** An offline Windows desktop toolkit from Whitepumpkin24, combining the original MediaMorph converter and Video and Image Compressor in the same dark WPF interface.

## Tools

| Tool | Features |
| --- | --- |
| Video compressor (FFmpeg) | Per-file target size in MB or KB; H.264 or H.265 (HEVC) in MP4, MKV or MOV; VP9 in WebM; AV1 in MP4, MKV or WebM (CPU); NVIDIA NVENC, Intel Quick Sync and AMD AMF detection for H.264/H.265; CPU fallback and optional forced CPU; selectable maximum height (Original, 480p, 720p, 1080p, 1440p, 2160p); automatic or manual audio bitrate; two-pass CPU encoding. |
| Image compressor (ImageMagick / CaesiumCLT) | Per-file target size; JPG, WebP, PNG output; adaptive quality and resolution; metadata removal; compatible ICC profiles; optional maximum dimensions and selectable engine. |
| Image converter (ImageMagick / CaesiumCLT) | Batch JPG, PNG, WebP and TIFF conversion; BMP and ICO with ImageMagick only; quality, maximum edge, metadata and output folder controls; single-size or multi-resolution icons. No target file size required. |
| Media converter (FFmpeg) | MP4, MKV, MOV, WebM, AVI, MP3, WAV, FLAC, AAC, OGG and M4A; audio extraction; audio-to-video with black background, waveform or JPG/PNG cover; audio bitrate and video height controls; optional metadata removal. |

All four tools use a visible file queue with Add files, Remove selected, Clear queue, and individual file status. Video and image compression have separate queues; adding files of the same type appends them without duplicating existing paths. Use Show log to display detailed compression messages while keeping the queue visible. All tools handle multiple files sequentially, show progress and support cancellation. Compression batches use one media type and apply the target size to each file. Existing output filenames are avoided in a batch; single-file compression asks before replacing a destination. Completed outputs are retained when cancelling. Video target sizes are estimates. Image compression outputs are verified against the requested limit.

H.264 remains the default for broad playback compatibility. H.265 can provide better compression efficiency at the same target size, but playback support varies by device and software. H.265 uses libx265 for CPU two-pass encoding and compatible HEVC GPU encoders when available; fallback retains H.265 rather than changing the selected codec.

AV1 uses libaom-av1 two-pass CPU encoding, which can be substantially slower than H.264. It is available in MP4 and MKV with AAC, or WebM with Opus. Playback compatibility depends on the device and player.

### Image conversion and Windows icons

Choose either ImageMagick or CaesiumCLT, add images, select an output format and folder, and convert the queue. Neither engine needs a target file size. Quality applies to JPG/WebP and defaults to 100 (maximum quality, not necessarily lossless); maximum edge is optional and does not upscale regular images. BMP input and BMP/ICO output require ImageMagick. ICO and BMP output choices are disabled with an explanation when CaesiumCLT is selected. For ICO output choose 16, 32, 48, 64, 128, 256 pixels or Multi-resolution (all six sizes in one file). Icons preserve proportions with transparent padding and may upscale small images to the selected icon size. ImageMagick converts the first frame/page of multi-image inputs. Originals are never overwritten by the Image Converter; outputs receive unique names.

### Advanced compression controls

Set a default target size for the queue, or select one or more files and click **Edit target** to override their target individually. Clicking a target value in the queue opens the same editor for that file only. Use **Use default** to clear an override. The queue displays original size, compressed size, and percentage saved (negative if the output is larger). Video maximum height never upscales the source; Original retains its dimensions subject to even encoder dimensions. Automatic audio bitrate uses 64 or 128 kbps based on the total bitrate budget, or select 64-320 kbps manually. The selected audio rate is deducted from the video bitrate budget, so very small targets may require a lower audio bitrate or larger target.

Select a tool using the navigation buttons at the top. MediaForge opens on Video Compressor on first launch and remembers the last active tool after a normal exit. Finish or cancel an active operation before switching tools. Each tool retains its own settings and processing logic.

Queue columns can be resized in all four tools: drag the divider at the right edge of a column header, or double-click it to fit the contents. Hover over a truncated filename to see its full name.

All four tools display a shared dark-themed completion dialog with completed, failed and cancelled counts. Single-file results include the output path; batches display one summary rather than a popup for every file. Open output folder opens a selected folder containing completed files.

## Security and processing limits

- All four tools validate local input and output paths. Network drives, alternate data streams, and filesystem reparse points (including symbolic links and junctions) are rejected. Removable local storage is supported.
- FFmpeg and FFprobe use restricted input protocols and demuxers for conversion and compression. The ImageMagick configuration allows only the required raster formats and ICC profiles and disables external delegates and filters.
- FFprobe and external image analysis calls are limited to 30 seconds per call. GPU capability checks are limited to 15 seconds per call. Image compression attempts and image conversion jobs using either engine are limited to 5 minutes each.
- Video compression and media conversion have no fixed total encoding deadline. If encoding progress stops advancing for 10 minutes, the operation is stopped and reported as failed. Batch processing continues after the active process has stopped and its temporary files have been cleaned up.
- These safeguards are not a sandbox. Use trusted media files and current, trusted dependency builds.

## Windows requirements

- Windows 10 or 11, x64.
- Windows PowerShell 5.1 with WPF; launch in STA mode.
- FFmpeg/FFprobe plus ImageMagick and CaesiumCLT for the complete feature set.

## Folder layout and dependencies

The two former applications share one FFmpeg build. Place binaries and original supporting files in the following locations:

```text
MediaForge/
  MediaForge.ps1
  Compression.psm1
  CompletionDialog.psm1
  ImageConverter.ps1
  Updater.psm1
  MediaForge.bat
  MediaForge.vbs
  MediaForge.ico
  MediaForge.iss
  README.md
  Agreement.txt
  LICENSE
  THIRD-PARTY-NOTICES.txt
  tools/
    ffmpeg.exe
    ffprobe.exe
    LICENSE-FFmpeg.txt
    README.txt
    imagemagick/
      magick.exe
      *.xml
      sRGB.icc
      LICENSE.txt
      NOTICE.txt
    caesium/
      caesiumclt.exe
      LICENSE.md
      README.md
  Installer/  (created when compiling)
```

Download trusted upstream builds if the binaries are absent: [FFmpeg essentials](https://www.gyan.dev/ffmpeg/builds/), [ImageMagick portable Windows build](https://imagemagick.org/download/), and [CaesiumCLT Windows x64 1.5.0 or newer](https://github.com/Lymphatus/caesium-clt/releases). Preserve original license and notice files. Executables and installers are excluded from source control; the compiled installer includes them.

If you download the source repository, supply `tools/ffmpeg.exe`, `tools/ffprobe.exe`, `tools/imagemagick/magick.exe`, and `tools/caesium/caesiumclt.exe` yourself. Keep the checked-in MediaForge `tools/imagemagick/policy.xml` rather than replacing it with the upstream default. Users of the complete installer do not need separate downloads.

## Run and install

Double-click `MediaForge.bat` or `MediaForge.vbs` after adding dependencies. Alternatively, open Windows PowerShell in this folder:

```powershell
powershell.exe -NoProfile -STA -File .\MediaForge.ps1
```

Compile `MediaForge.iss` with Inno Setup to build `Installer\MediaForge-Setup-2.4.2.exe`. Setup retains the original MediaMorph per-user installation identity and optional execution-policy confirmation, without changing policy automatically or bypassing managed policy. The older Video and Image Compressor remains a separate installation and can be uninstalled independently.

MediaForge uses its own Windows taskbar identity and existing `MediaForge.ico`, with matching Start menu and desktop shortcuts. If an older pinned shortcut still shows the PowerShell icon after upgrading, unpin that shortcut and pin MediaForge again from the Start menu.

The installer shows the agreement and includes third-party documentation. Before public distribution, confirm the exact corresponding source and obligations of the specific bundled FFmpeg build; see `THIRD-PARTY-NOTICES.txt`.

## Check for updates

MediaForge 2.2.0 adds an optional in-app updater. Click **Check for updates** in the top-right corner. It checks the latest stable published release of [Whitepumpkin24/MediaForge](https://github.com/Whitepumpkin24/MediaForge/releases), compares the version, and shows release notes. Select **Update now** to download and verify the installer, then close MediaForge and open the normal installer wizard. Unsigned installers require additional confirmation; corrupted, invalidly signed or unverified downloads are refused. There are no silent installations or automatic network checks. Media processing remains offline, and active operations must finish or be cancelled before updating.

For every future release, use a stable tag such as `v2.4.2` and upload an installer asset named exactly `MediaForge-Setup-2.4.2.exe`. The updater requires GitHub's SHA-256 asset digest and matching file size. Keep the existing Inno Setup AppId and increment the version in all project files. A checksum verifies download integrity against GitHub's release metadata, not independent publisher identity; signing releases is recommended. Verified downloads are stored in `%LOCALAPPDATA%\MediaForge\Updates`. Users of older versions must install v2.2.0 once manually to enable in-app updates.

Updates download the full installer using a 4 MiB buffer without fixed polling delays. The update window displays transfer speed, estimated time remaining, and a separate integrity verification status. Actual transfer speed depends on the connection and GitHub's delivery service.

## Diagnostics and tests

Unexpected compressor errors are recorded in `%LOCALAPPDATA%\MediaForge\error.log`; rotation uses a 5 MB limit and retains three backups. Temporary files and engine logs are cleaned up after processing.

```powershell
powershell.exe -NoProfile -STA -File .\MediaForge.ps1 -SelfTest
powershell.exe -NoProfile -STA -File .\MediaForge.ps1 -ValidateUI
```

The first checks the conversion arguments; the second verifies the WPF controls and navigation, including both compression modes and the Image Converter's engine-specific ICO controls. Test actual media processing before releasing.
