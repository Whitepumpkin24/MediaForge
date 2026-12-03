# MediaForge | Restricted, local SVG/SVGZ input preparation.
# Accept a bounded subset of self-contained SVG artwork, never arbitrary XML or remote resources.
$script:VectorExtensions = @('.svg','.svgz')
$script:VectorMaxBytes = 4MB
$script:VectorNamespace = 'http://www.w3.org/2000/svg'
$script:VectorElements = @('svg','g','defs','path','rect','circle','ellipse','line','polyline','polygon','linearGradient','radialGradient','stop','clipPath','title','desc','text','tspan')
$script:VectorAttributes = @('id','version','viewBox','width','height','preserveAspectRatio','x','y','x1','x2','y1','y2','cx','cy','r','rx','ry','fx','fy','fr','d','points','transform','fill','fill-opacity','fill-rule','stroke','stroke-width','stroke-opacity','stroke-linecap','stroke-linejoin','stroke-miterlimit','stroke-dasharray','stroke-dashoffset','opacity','color','clip-path','clip-rule','clipPathUnits','gradientUnits','gradientTransform','spreadMethod','offset','stop-color','stop-opacity','font-family','font-size','font-weight','font-style','text-anchor','dominant-baseline','dx','dy','rotate','letter-spacing')
$script:VectorStyleProperties = @('fill','fill-opacity','fill-rule','stroke','stroke-width','stroke-opacity','stroke-linecap','stroke-linejoin','stroke-miterlimit','stroke-dasharray','stroke-dashoffset','opacity','color','clip-path','clip-rule','stop-color','stop-opacity','font-family','font-size','font-weight','font-style','text-anchor','dominant-baseline','letter-spacing')

function Test-VectorInput([string]$Path) {
    return [IO.Path]::GetExtension($Path).ToLowerInvariant() -in $script:VectorExtensions
}

function Get-SafeVectorAttribute([string]$Name,[string]$Value) {
    if ($Name -cnotin $script:VectorAttributes -or $Value.Length -gt 262144) { throw "Unsupported SVG attribute: $Name." }
    # Paint and clipping may reference an ID inside the same document only.
    if ($Value -match '(?i)url\s*\(') {
        if ($Name -notin @('fill','stroke','clip-path') -or $Value -cnotmatch '^url\(#[A-Za-z_][A-Za-z0-9_.:-]*\)$') { throw 'Only local SVG paint and clipping references are supported.' }
    } elseif ($Value -match '[\\<>@;]' -or $Value -match '(?i)(?:https?|file|data):|/\*|\*/') { throw 'External SVG resources are not supported.' }
    elseif ($Value -match '\(' -and $Name -cnotin @('transform','gradientTransform','fill','stroke','color','stop-color')) { throw 'Unsupported SVG attribute function.' }
    return $Value
}

function Assert-VectorDimension([string]$Value,[int]$Dpi) {
    if ($Value -cnotmatch '^([0-9]+(?:\.[0-9]+)?|\.[0-9]+)(px|in|cm|mm|pt|pc|%)?$') { throw 'Unsupported SVG canvas dimension.' }
    $number = [double]::Parse($Matches[1],[Globalization.CultureInfo]::InvariantCulture)
    $unit = $Matches[2]
    if ($number -le 0 -or [double]::IsInfinity($number)) { throw 'Invalid SVG canvas dimension.' }
    $pixels = switch ($unit) { 'in' {$number*$Dpi} 'cm' {$number*$Dpi/2.54} 'mm' {$number*$Dpi/25.4} 'pt' {$number*$Dpi/72} 'pc' {$number*$Dpi/6} '%' {if ($number -gt 100) {throw 'SVG percentage dimension exceeds 100%.'}; 0} default {$number*$Dpi/96} }
    if ($pixels -gt 8192) { throw 'SVG canvas exceeds 8192 pixels at the selected DPI.' }
}

function Write-SafeVectorInput([string]$Path,[string]$Stage,[int]$Dpi=96) {
    if ($Dpi -notin @(96,150,200,300)) { throw 'Unsupported SVG rendering DPI.' }
    $source = Get-LocalPath $Path
    $size = (Get-Item -LiteralPath $source).Length
    if ($size -le 0 -or $size -gt $script:VectorMaxBytes) { throw 'SVG input must be at most 4 MiB.' }
    $file = [IO.File]::OpenRead($source)
    $memory = New-Object IO.MemoryStream
    $gzip = $null; $reader = $null; $writer = $null
    $destination = Join-Path (Get-LocalPath $Stage -Directory) 'vector-input.svg'
    try {
        $stream = $file
        if ([IO.Path]::GetExtension($source) -ieq '.svgz') { $gzip = [IO.Compression.GZipStream]::new($file,[IO.Compression.CompressionMode]::Decompress,$true); $stream = $gzip }
        $buffer = New-Object byte[] 65536
        while (($count = $stream.Read($buffer,0,$buffer.Length)) -gt 0) {
            if ($memory.Length + $count -gt $script:VectorMaxBytes) { throw 'Expanded SVG exceeds the 4 MiB limit.' }
            $memory.Write($buffer,0,$count)
        }
        $memory.Position = 0
        $settings = New-Object Xml.XmlReaderSettings
        $settings.DtdProcessing = [Xml.DtdProcessing]::Prohibit
        $settings.XmlResolver = $null
        $settings.MaxCharactersInDocument = $script:VectorMaxBytes
        $reader = [Xml.XmlReader]::Create($memory,$settings)
        $writer = [Xml.XmlWriter]::Create($destination)
        $seenRoot = $false; $elementCount = 0
        while ($reader.Read()) {
            if ($reader.Depth -gt 64) { throw 'SVG nesting exceeds the supported limit.' }
            switch ($reader.NodeType) {
                ([Xml.XmlNodeType]::Element) {
                    $name = $reader.LocalName
                    if ($reader.NamespaceURI -cne $script:VectorNamespace -or $name -cnotin $script:VectorElements) { throw "Unsupported SVG element: $name." }
                    if (-not $seenRoot) { if ($name -cne 'svg' -or $reader.Depth -ne 0) { throw 'Expected an SVG document.' }; $seenRoot = $true }
                    $elementCount++; if ($elementCount -gt 20000) { throw 'SVG contains too many elements.' }
                    $empty = $reader.IsEmptyElement
                    $rootElement = $reader.Depth -eq 0
                    $writer.WriteStartElement($name,$script:VectorNamespace)
                    if ($reader.MoveToFirstAttribute()) {
                        do {
                            if ($reader.NamespaceURI -eq 'http://www.w3.org/2000/xmlns/') { continue }
                            if ($reader.NamespaceURI) { throw 'Namespaced SVG attributes are not supported.' }
                            $attr = $reader.LocalName; $value = $reader.Value
                            if ($attr -ceq 'style') {
                                $pairs = @()
                                foreach ($declaration in ($value -split ';')) {
                                    if (-not $declaration.Trim()) { continue }
                                    $pair = $declaration -split ':',2
                                    if ($pair.Count -ne 2 -or $pair[0].Trim() -cnotin $script:VectorStyleProperties) { throw 'Unsupported SVG style property.' }
                                    $property = $pair[0].Trim(); $safe = Get-SafeVectorAttribute $property $pair[1].Trim()
                                    $pairs += "${property}:$safe"
                                }
                                $writer.WriteAttributeString('style',($pairs -join ';'))
                            } else {
                                if ($rootElement -and $attr -cin @('width','height')) { Assert-VectorDimension $value $Dpi }
                                if ($rootElement -and $attr -ceq 'viewBox') {
                                    $parts = @($value.Trim() -split '[,\s]+')
                                    if ($parts.Count -ne 4 -or @($parts | Where-Object { $_ -notmatch '^-?(?:\d+(?:\.\d+)?|\.\d+)$' }).Count) { throw 'Unsupported SVG viewBox.' }
                                    Assert-VectorDimension $parts[2] $Dpi; Assert-VectorDimension $parts[3] $Dpi
                                }
                                $writer.WriteAttributeString($attr,(Get-SafeVectorAttribute $attr $value))
                            }
                        } while ($reader.MoveToNextAttribute())
                        [void]$reader.MoveToElement()
                    }
                    if ($empty) { $writer.WriteEndElement() }
                }
                ([Xml.XmlNodeType]::EndElement) { $writer.WriteEndElement() }
                ([Xml.XmlNodeType]::Text) { $writer.WriteString($reader.Value) }
                ([Xml.XmlNodeType]::Whitespace) { $writer.WriteWhitespace($reader.Value) }
                ([Xml.XmlNodeType]::SignificantWhitespace) { $writer.WriteWhitespace($reader.Value) }
                ([Xml.XmlNodeType]::XmlDeclaration) { }
                ([Xml.XmlNodeType]::Comment) { }
                default { throw 'Unsupported XML content in SVG.' }
            }
        }
        if (-not $seenRoot) { throw 'SVG document has no root element.' }
        $writer.Flush()
    } finally {
        if ($writer) { $writer.Dispose() }; if ($reader) { $reader.Dispose() }; if ($gzip) { $gzip.Dispose() }
        $memory.Dispose(); $file.Dispose()
    }
    return $destination
}

# Offline preparation test: exercises both XML and gzip input without network access.
function Test-VectorInputPreparation {
    $folder = Join-Path (Get-LocalPath ([IO.Path]::GetTempPath()) -Directory) ('mf-vector-test-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($folder)
    $svgPath = Join-Path $folder 'test.svg'
    $svgzPath = Join-Path $folder 'test.svgz'
    $stagedPath = Join-Path $folder 'vector-input.svg'
    try {
        $sample = '<svg xmlns="http://www.w3.org/2000/svg" width="64" height="32" viewBox="0 0 64 32"><rect width="32" height="32" fill="#38bdf8"/></svg>'
        [IO.File]::WriteAllText($svgPath,$sample,[Text.Encoding]::UTF8)
        $file = [IO.File]::Create($svgzPath)
        try {
            $gzip = [IO.Compression.GZipStream]::new($file,[IO.Compression.CompressionMode]::Compress,$true)
            try { $bytes = [Text.Encoding]::UTF8.GetBytes($sample); $gzip.Write($bytes,0,$bytes.Length) } finally { $gzip.Dispose() }
        } finally { $file.Dispose() }
        foreach ($path in @($svgPath,$svgzPath)) {
            $result = Write-SafeVectorInput $path $folder 96
            if ($result -ne $stagedPath -or -not [IO.File]::Exists($result)) { throw 'Vector preparation test failed.' }
            [xml]$document = [IO.File]::ReadAllText($result)
            if ($document.DocumentElement.LocalName -ne 'svg' -or $document.DocumentElement.NamespaceURI -ne $script:VectorNamespace) { throw 'Vector document rewrite failed.' }
        }
    } finally {
        foreach ($path in @($svgPath,$svgzPath,$stagedPath)) { if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) } }
        [IO.Directory]::Delete($folder,$false)
    }
}
