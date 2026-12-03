# MediaForge | VTracer 1.0 CLI integration (local raster-to-SVG tracing).
$script:VectorTraceExtensions = @('.png','.jpg','.jpeg')
$script:VectorTracePresets = @{ 'Poster'='poster'; 'Photo'='photo'; 'Black & white'='bw' }

function Test-VectorTraceInput([string]$Path) {
    return [IO.Path]::GetExtension($Path).ToLowerInvariant() -in $script:VectorTraceExtensions
}

function Get-VectorTraceArguments($Settings,[string]$InputPath,[string]$Stage) {
    if (-not (Test-VectorTraceInput $InputPath) -or $Settings.Format -ne 'SVG') { throw 'VTracer accepts PNG and JPEG input and produces SVG.' }
    $preset = $script:VectorTracePresets[[string]$Settings.TracePreset]
    $mode = ([string]$Settings.TraceMode).ToLowerInvariant()
    $precision = [int]$Settings.TracePrecision
    $speckle = [int]$Settings.TraceSpeckle
    if (-not $preset -or $mode -notin @('spline','polygon','pixel') -or $precision -lt 1 -or $precision -gt 8 -or $speckle -lt 0 -or $speckle -gt 128) { throw 'Invalid vector tracing settings.' }
    $arguments = @('--input',$InputPath,'--output',(Join-Path $Stage 'image.svg'),'--preset',$preset,'--mode',$mode,'--filter-speckle',[string]$speckle)
    if ($preset -ne 'bw') { $arguments += @('--color-precision',[string]$precision) }
    return $arguments
}

function Assert-VectorTraceOutput([string]$Path) {
    $local = Get-LocalPath $Path
    $length = (Get-Item -LiteralPath $local).Length
    if ($length -le 0 -or $length -gt 64MB) { throw 'VTracer output is empty or exceeds 64 MiB.' }
    $settings = New-Object Xml.XmlReaderSettings
    $settings.DtdProcessing = [Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver = $null
    $settings.MaxCharactersInDocument = 64MB
    $reader = [Xml.XmlReader]::Create($local,$settings)
    try {
        if ($reader.MoveToContent() -ne [Xml.XmlNodeType]::Element -or $reader.LocalName -cne 'svg' -or $reader.NamespaceURI -cne 'http://www.w3.org/2000/svg') { throw 'VTracer did not produce an SVG document.' }
        while ($reader.Read()) { if ($reader.Depth -gt 64) { throw 'VTracer output exceeds the supported XML nesting limit.' } }
    } finally { $reader.Dispose() }
}
