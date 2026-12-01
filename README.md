# MediaForge 2.2.0

**Transform your media.** An offline Windows desktop toolkit from Whitepumpkin24, combining the original MediaMorph converter and Video and Image Compressor in the same dark WPF interface.

## Tools

| Tool | Features |
| --- | --- |
| Video compressor (FFmpeg) | Per-file target size in MB or KB; H.264 or H.265 (HEVC) in MP4, MKV or MOV; VP9 in WebM; NVIDIA NVENC, Intel Quick Sync and AMD AMF detection per codec; CPU fallback and optional forced CPU; optional 720p downscaling; two-pass CPU encoding. |
| Image compressor (ImageMagick / CaesiumCLT) | Per-file target size; JPG, WebP, PNG output; adaptive quality and resolution; metadata removal; compatible ICC profiles; optional maximum dimensions and selectable engine. |
| Media converter (FFmpeg) | MP4, MKV, MOV, WebM, AVI, MP3, WAV, FLAC, AAC, OGG and M4A; audio extraction; audio-to-video with black background, waveform or JPG/PNG cover; audio bitrate and video height controls; optional metadata removal. |

All three tools use a visible file queue with Add files, Remove selected, Clear queue, and individual file status. Video and image compression have separate queues; adding files of the same type appends them without duplicating existing paths. Use Show log to display detailed compression messages while keeping the queue visible. All tools handle multiple files sequentially, show progress and support cancellation. Compression batches use one media type and apply the target size to each file. Existing output filenames are avoided in a batch; single-file compression asks before replacing a destination. Completed outputs are retained when cancelling. Video target sizes are estimates. Image outputs are verified against the requested limit.

H.264 remains the default for broad playback compatibility. H.265 can provide better compression efficiency at the same target size, but playback support varies by device and software. H.265 uses libx265 for CPU two-pass encoding and compatible HEVC GPU encoders when available; fallback retains H.265 rather than changing the selected codec.

Select a tool using the navigation buttons at the top. MediaForge opens on Video Compressor on first launch and remembers the last active tool after a normal exit. Finish or cancel an active operation before switching tools. Each tool retains its own settings and processing logic.

## Security and processing limits

- All three tools validate local input and output paths. Network drives, alternate data streams, and filesystem reparse points (including symbolic links and junctions) are rejected. Removable local storage is supported.
- FFmpeg and FFprobe use restricted input protocols and demuxers for conversion and compression. The ImageMagick configuration allows only the required raster formats and ICC profiles and disables external delegates and filters.
- FFprobe and external image analysis calls are limited to 30 seconds per call. GPU capability checks are limited to 15 seconds per call. Image compression attempts using either engine are limited to 5 minutes each.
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

Compile `MediaForge.iss` with Inno Setup to build `Installer\MediaForge-Setup-2.2.0.exe`. Setup retains the original MediaMorph per-user installation identity and optional execution-policy confirmation, without changing policy automatically or bypassing managed policy. The older Video and Image Compressor remains a separate installation and can be uninstalled independently.

The installer shows the agreement and includes third-party documentation. Before public distribution, confirm the exact corresponding source and obligations of the specific bundled FFmpeg build; see `THIRD-PARTY-NOTICES.txt`.

## Check for updates

MediaForge 2.2.0 adds an optional in-app updater. Click **Check for updates** in the top-right corner. It checks the latest stable published release of [Whitepumpkin24/MediaForge](https://github.com/Whitepumpkin24/MediaForge/releases), compares the version, and shows release notes. Select **Update now** to download and verify the installer, then close MediaForge and open the normal installer wizard. Unsigned installers require additional confirmation; corrupted, invalidly signed or unverified downloads are refused. There are no silent installations or automatic network checks. Media processing remains offline, and active operations must finish or be cancelled before updating.

For every future release, use a stable tag such as `v2.3.0` and upload an installer asset named exactly `MediaForge-Setup-2.3.0.exe`. The updater requires GitHub's SHA-256 asset digest and matching file size. Keep the existing Inno Setup AppId and increment the version in all project files. A checksum verifies download integrity against GitHub's release metadata, not independent publisher identity; signing releases is recommended. Verified downloads are stored in `%LOCALAPPDATA%\MediaForge\Updates`. Users of older versions must install v2.2.0 once manually to enable in-app updates.

## Diagnostics and tests

Unexpected compressor errors are recorded in `%LOCALAPPDATA%\MediaForge\error.log`; rotation uses a 5 MB limit and retains three backups. Temporary files and engine logs are cleaned up after processing.

```powershell
powershell.exe -NoProfile -STA -File .\MediaForge.ps1 -SelfTest
powershell.exe -NoProfile -STA -File .\MediaForge.ps1 -ValidateUI
```

The first checks the conversion arguments; the second verifies the WPF controls and navigation, including both compression modes. Test actual media processing before releasing.
