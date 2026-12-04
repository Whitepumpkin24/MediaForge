# MediaForge 2.5.1

**Transform your media.** An offline Windows desktop toolkit from Whitepumpkin24, combining the original MediaMorph converter and Video and Image Compressor in the same dark WPF interface.

## Tools

| Tool | Features |
| --- | --- |
| Video compressor (FFmpeg) | Per-file target size in MB or KB; H.264 or H.265 (HEVC) in MP4, MKV or MOV; VP9 in WebM; AV1 in MP4, MKV or WebM (CPU); NVIDIA NVENC, Intel Quick Sync and AMD AMF detection for H.264/H.265; CPU fallback and optional forced CPU; selectable maximum height (Original, 480p, 720p, 1080p, 1440p, 2160p); automatic or manual audio bitrate; two-pass CPU encoding. |
| Image compressor (ImageMagick / CaesiumCLT) | Per-file target size; JPG, WebP, PNG output; adaptive quality and resolution; metadata removal; compatible ICC profiles; optional maximum dimensions and selectable engine. |
| Image converter (ImageMagick / CaesiumCLT) | Batch JPG, PNG, WebP and TIFF conversion; BMP/ICO output with ImageMagick only; quality, maximum edge, metadata and output folder controls; single-size or multi-resolution icons. No target file size required. |
| SVG converter (ImageMagick / VTracer) | Bidirectional vector conversion: render SVG/SVGZ to JPG, PNG, WebP, TIFF, BMP or ICO with ImageMagick, or trace PNG/JPEG into SVG paths with VTracer. Separate queues, rendering DPI and tracing presets. |
| Media converter (FFmpeg) | MP4, MKV, MOV, WebM, AVI, MP3, WAV, FLAC, AAC, OGG and M4A; audio extraction; audio-to-video with black background, waveform or JPG/PNG cover; audio bitrate and video height controls; optional metadata removal. |

All five tools use a visible file queue with Add files, Remove selected, Clear queue, and individual file status. Each tool keeps its own queue; adding files of the same type appends them without duplicating existing paths. Use Show log to display detailed compression messages while keeping the queue visible. All tools handle multiple files sequentially, show progress and support cancellation. Compression batches use one media type and apply the target size to each file. Existing output filenames are avoided in a batch; single-file compression asks before replacing a destination. Completed outputs are retained when cancelling. Video target sizes are estimates. Image compression outputs are verified against the requested limit.

H.264 remains the default for broad playback compatibility. H.265 can provide better compression efficiency at the same target size, but playback support varies by device and software. H.265 uses libx265 for CPU two-pass encoding and compatible HEVC GPU encoders when available; fallback retains H.265 rather than changing the selected codec.

AV1 uses libaom-av1 two-pass CPU encoding, which can be substantially slower than H.264. It is available in MP4 and MKV with AAC, or WebM with Opus. Playback compatibility depends on the device and player.

### Image conversion and Windows icons

Choose either ImageMagick or CaesiumCLT, add images, select an output format and folder, and convert the queue. Neither engine needs a target file size. Quality applies to JPG/WebP and defaults to 100 (maximum quality, not necessarily lossless); maximum edge is optional and does not upscale regular images. BMP input and BMP/ICO output require ImageMagick. ICO and BMP output choices are disabled with an explanation when CaesiumCLT is selected. For ICO output choose 16, 32, 48, 64, 128, 256 pixels or Multi-resolution (all six sizes in one file). Icons preserve proportions with transparent padding and may upscale small images to the selected icon size. ImageMagick converts the first frame/page of multi-image inputs. Originals are never overwritten by the Image Converter; outputs receive unique names.

### SVG conversion

Open the dedicated **SVG Converter** tab and add or drag in SVG/SVGZ or PNG/JPEG files. MediaForge automatically selects ImageMagick for SVG/SVGZ input and raster output, or VTracer for PNG/JPEG input and SVG output. The engine display is read-only. Selecting an output format switches to the corresponding queue; adding mixed input types places them in their respective queues and selects the first compatible direction. The other queue count remains visible, so no files are lost when changing directions. The Image Converter remains raster-only. Output choices requiring an unavailable engine are disabled.

- **ImageMagick (Vector to image):** Choose 96 (default), 150, 200 or 300 DPI and a raster output format (PNG by default). Higher DPI increases rendering resolution. Supported artwork is a restricted, self-contained SVG subset (basic shapes, paths, gradients, clipping, text and supported inline presentation styles). External resources, scripts, unsupported elements/attributes and XML document types are rejected. Input and expanded SVG are limited to 4 MiB, and the vector canvas is limited to 8192 pixels per edge at the selected DPI. Some complex SVG exports may need simplification before conversion.
- **VTracer (Image to vector):** Select Poster, Photo or Black & white, Spline/Polygon/Pixel curve fitting, color precision and speckle filtering. SVG is the sole output format. Tracing approximates the original artwork using vector paths rather than simply embedding the raster image; output quality and complexity depend on the source. Source files and generated SVGs are limited to 64 MiB. Generated SVGs exceeding the ImageMagick rendering limits may need simplification before converting back.

Select one raster image and choose **Preview** to compare the original and traced result side by side. Change tracing presets, curve fitting, color precision or speckle filtering to refresh the preview automatically after a short delay. Both panes share zoom and scrolling. The preview uses a temporary image with a maximum edge of 640 pixels; **Apply settings** copies the chosen controls back to the SVG conversion queue, and final conversion uses the full-resolution source. Preview settings may produce slightly different detail at full resolution, especially pixel-based speckle filtering. Preview generation does not overwrite or publish any output files.

No Ghostscript is required.

### Advanced compression controls

Set a default target size for the queue, or select one or more files and click **Edit target** to override their target individually. Clicking a target value in the queue opens the same editor for that file only. Use **Use default** to clear an override. The queue displays original size, compressed size, and percentage saved (negative if the output is larger). Video maximum height never upscales the source; Original retains its dimensions subject to even encoder dimensions. Automatic audio bitrate uses 64 or 128 kbps based on the total bitrate budget, or select 64-320 kbps manually. The selected audio rate is deducted from the video bitrate budget, so very small targets may require a lower audio bitrate or larger target.

Select a tool using the navigation buttons at the top. MediaForge opens on Video Compressor on first launch and remembers the last active tool after a normal exit. Finish or cancel an active operation before switching tools. Each tool retains its own settings and processing logic.

Queue columns can be resized in all five tools: drag the divider at the right edge of a column header, or double-click it to fit the contents. Hover over a truncated filename to see its full name.

All five tools display a shared dark-themed completion dialog with completed, failed and cancelled counts. Single-file converters show the proposed filename in the output field and the actual filename after completion. Use Output folder to change the destination. Single-file results offer Show in folder, which highlights the completed file in Explorer; batch results open the selected output folder and display one summary rather than a popup for every file.

## Security and processing limits

- All five tools validate local input and output paths. Network drives, alternate data streams, and filesystem reparse points (including symbolic links and junctions) are rejected. Removable local storage is supported.
- FFmpeg and FFprobe use restricted input protocols and demuxers for conversion and compression. The ImageMagick configuration restricts coders to required raster formats, ICC profiles, ICO output and SVG input; external delegates and filters remain disabled. Vector input is bounded, validated, rewritten and passed to the renderer through standard input; these safeguards are not a sandbox.
- FFprobe and external image analysis calls are limited to 30 seconds per call. GPU capability checks are limited to 15 seconds per call. Image compression attempts and image conversion jobs using either engine are limited to 5 minutes each.
- Video compression and media conversion have no fixed total encoding deadline. If encoding progress stops advancing for 10 minutes, the operation is stopped and reported as failed. Batch processing continues after the active process has stopped and its temporary files have been cleaned up.
- These safeguards are not a sandbox. Use trusted media files and current, trusted dependency builds.

## Windows requirements

- Windows 10 or 11, x64.
- Windows PowerShell 5.1 with WPF; launch in STA mode.
- FFmpeg/FFprobe plus ImageMagick, CaesiumCLT and VTracer for the complete feature set.

## Folder layout and dependencies

The two former applications share one FFmpeg build. Place binaries and original supporting files in the following locations:

```text
MediaForge/
  MediaForge.ps1
  Compression.psm1
  CompletionDialog.psm1
  ImageConverter.ps1
  VectorInput.ps1
  VectorTrace.ps1
  VectorPreview.ps1
  Updater.psm1
  MediaForge.bat
  MediaForge.vbs
  MediaForge.ico
  MediaForge.iss
  README.md
  Agreement.txt
  LICENSE
  THIRD-PARTY-NOTICES.txt
  THIRD-PARTY-BUILD-INFO.txt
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
    vtracer/
      vtracer.exe
      LICENSE.txt
      README.md
    licenses/   (additional dependency license texts and notices, when supplied)
    source/     (complete corresponding source archives, when supplied)
  Installer/  (created when compiling)
```

Download trusted upstream builds if the binaries are absent: [FFmpeg essentials](https://www.gyan.dev/ffmpeg/builds/), [ImageMagick portable Windows build](https://imagemagick.org/download/), [CaesiumCLT Windows x64 1.5.0 or newer](https://github.com/Lymphatus/caesium-clt/releases), and [VTracer 1.0.0 Windows x64 CLI](https://github.com/visioncortex/vtracer/releases/tag/1.0.0) (`vtracer-x86_64-pc-windows-msvc.zip`). Preserve original license and notice files. Executables and installers are excluded from source control; the compiled installer includes them.

If you download the source repository, supply `tools/ffmpeg.exe`, `tools/ffprobe.exe`, `tools/imagemagick/magick.exe`, `tools/caesium/caesiumclt.exe`, and `tools/vtracer/vtracer.exe` yourself. Keep the checked-in MediaForge `tools/imagemagick/policy.xml` rather than replacing it with the upstream default. Users of the complete installer do not need separate downloads.

## Run and install

Double-click `MediaForge.bat` or `MediaForge.vbs` after adding dependencies. Alternatively, open Windows PowerShell in this folder:

```powershell
powershell.exe -NoProfile -STA -File .\MediaForge.ps1
```

Compile `MediaForge.iss` with Inno Setup to build `Installer\MediaForge-Setup-2.5.1.exe`. Setup retains the original MediaMorph per-user installation identity and optional execution-policy confirmation, without changing policy automatically or bypassing managed policy. The older Video and Image Compressor remains a separate installation and can be uninstalled independently.

MediaForge uses its own Windows taskbar identity and existing `MediaForge.ico`, with matching Start menu and desktop shortcuts. If an older pinned shortcut still shows the PowerShell icon after upgrading, unpin that shortcut and pin MediaForge again from the Start menu.

The installer shows the agreement and includes `THIRD-PARTY-NOTICES.txt`, `THIRD-PARTY-BUILD-INFO.txt`, and the original license and documentation files. The build information records the versions, binary SHA-256 hashes and FFmpeg configuration. MediaForge's own source remains MIT-licensed; the separate engines retain their own licenses.

The bundled FFmpeg and FFprobe binaries are from [Gyan's FFmpeg builds](https://www.gyan.dev/ffmpeg/builds/). The original build README identifies the upstream [FFmpeg source revision 946fcce07b](https://github.com/FFmpeg/FFmpeg/commit/946fcce07b) and documents the included libraries and build features. See `THIRD-PARTY-BUILD-INFO.txt` for additional build details.

### Public redistribution checklist

Before publishing a binary release:

- Confirm the included VTracer CLI corresponds to the intended 1.0.0 release. Retain its original MIT copyright and license text and collect the applicable dependency-specific license texts and notices for the exact CLI build. The upstream source and `Cargo.lock` can help identify dependencies; a top-level license alone is not a complete dependency audit. Review CaesiumCLT's bundled dependencies in the same way.
- Retain the original ImageMagick license and `NOTICE.txt`, CaesiumCLT license, FFmpeg GPLv3 text, and all applicable additional notices. Place additional license texts and notices in `tools/licenses/` (for example `tools/licenses/vtracer/` and `tools/licenses/caesium/`); setup includes this directory when present.
- The bundled static FFmpeg/FFprobe 9.0.2 build reports GPL version 3 or later. Obtain the exact complete corresponding source, including required linked libraries, patches and build materials, and provide users equivalent access at no additional charge. The upstream revision and configuration in `THIRD-PARTY-BUILD-INFO.txt` are identification aids, not the complete corresponding source. Either include the corresponding source under `tools/source/` or publish it alongside the installer with clear access instructions. Keep it available for the relevant releases. See the [GNU GPL FAQ](https://www.gnu.org/licenses/gpl-faq.html#SourceAndBinaryOnDifferentSites) and [FFmpeg licensing guidance](https://ffmpeg.org/legal.html).
- Recheck the build information if a binary changes; release metadata and the installer must refer to the actual files distributed. Open-source copyright licenses do not automatically settle all codec patent or trademark questions; consider applicable rights in the jurisdictions where you distribute the software.

The source and additional notice directories are optional for compiling and local testing, not a waiver of the requirements for public redistribution. Do not publish a full installer until the applicable obligations are satisfied.

## Check for updates

Enable **Include pre-releases** in the update dialog to check the newest 100 published releases, including experimental builds, and select the highest supported numeric version. The checkbox starts unchecked each time; changing it rechecks GitHub. Use a numeric tag such as `v2.5.2` and the matching `MediaForge-Setup-2.5.2.exe` asset, then mark the GitHub release as a pre-release. Drafts and nonnumeric tags (such as `v2.5.2-beta`) are not supported. A stable release with the same version number as an installed preview is not offered; publish the next numeric version for the stable upgrade.

MediaForge 2.2.0 adds an optional in-app updater. Click **Check for updates** in the top-right corner. It checks the latest stable published release of [Whitepumpkin24/MediaForge](https://github.com/Whitepumpkin24/MediaForge/releases), compares the version, and shows release notes. Select **Update now** to download and verify the installer, then close MediaForge and open the normal installer wizard. Unsigned installers require additional confirmation; corrupted, invalidly signed or unverified downloads are refused. There are no silent installations or automatic network checks. Media processing remains offline, and active operations must finish or be cancelled before updating.

For every future release, use a stable tag such as `v2.5.1` and upload an installer asset named exactly `MediaForge-Setup-2.5.1.exe`. The updater requires GitHub's SHA-256 asset digest and matching file size. Keep the existing Inno Setup AppId and increment the version in all project files. A checksum verifies download integrity against GitHub's release metadata, not independent publisher identity; signing releases is recommended. Verified downloads are stored in `%LOCALAPPDATA%\MediaForge\Updates`. Users of versions earlier than v2.2.0 must install a newer release manually to enable in-app updates.

Updates download the full installer using .NET's native `CopyToAsync()` with a 4 MiB buffer when the HTTP response supplies the exact expected uncompressed content length. A bounded streaming loop remains available for other responses and release metadata. The asynchronous transfer continues independently of progress sampling. The update window displays transfer speed, estimated time remaining, and a separate integrity verification status. Actual transfer speed depends on the connection and GitHub's delivery service.

## Diagnostics and tests

Unexpected compressor errors are recorded in `%LOCALAPPDATA%\MediaForge\error.log`; rotation uses a 5 MB limit and retains three backups. Temporary files and engine logs are cleaned up after processing.

```powershell
powershell.exe -NoProfile -STA -File .\MediaForge.ps1 -SelfTest
powershell.exe -NoProfile -STA -File .\MediaForge.ps1 -ValidateUI
```

The first checks the conversion arguments; the second verifies the WPF controls and navigation, including both compression modes, the Image Converter's engine-specific ICO controls, the SVG Converter and its tracing preview, output display, the shared completion dialog, and the updater's release selection. Test actual media processing before releasing.
