# Generates vendored Tech Stack strips: one SVG per category per theme,
# with skillicons' baked 44-unit gaps (8.25px at 48px render height) and
# locally-authored icons appended using the same gap.
# Skillicons source: https://github.com/tandpfun/skill-icons (MIT).

$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion.Major -lt 6) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
}

if ([string]::IsNullOrWhiteSpace($PSScriptRoot)) { throw 'Script must be run from a file so $PSScriptRoot is set.' }
$assets = Join-Path $PSScriptRoot '..\assets'
if (-not (Test-Path -LiteralPath $assets -PathType Container)) { throw "Assets directory not found: $assets" }
$utf8NoBom = [Text.UTF8Encoding]::new($false)

$categories = @(
    @{ name = 'languages'; icons = 'ts,js,py,php';                       custom = @() }
    @{ name = 'frontend';  icons = 'react,vue,tailwind,htmx,html,css';   custom = @('shadcn', 'daisyui') }
    @{ name = 'backend';   icons = 'nestjs,django,laravel';              custom = @() }
    @{ name = 'data';      icons = 'graphql,apollo,postgres,prisma';     custom = @('swagger') }
    @{ name = 'tools';     icons = 'git,github,vscode';                  custom = @('codex', 'claudecode') }
)

function Read-SvgXml {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { throw 'Empty SVG content' }
    $settings = [Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing = 'Prohibit'
    $sr = [IO.StringReader]::new($Text)
    $reader = [Xml.XmlReader]::Create($sr, $settings)
    try {
        $doc = [xml]::new()
        $doc.Load($reader)
    } finally {
        $reader.Dispose()
        $sr.Dispose()
    }
    if ($null -eq $doc.DocumentElement -or $doc.DocumentElement.LocalName -ne 'svg') {
        throw "Expected <svg> root element, got <$($doc.DocumentElement.LocalName)>"
    }
    return $doc
}

function Get-SkilliconsStrip {
    param([string]$Icons, [string]$Theme)
    $url = "https://skillicons.dev/icons?i=$([uri]::EscapeDataString($Icons))&theme=$([uri]::EscapeDataString($Theme))&perline=50"
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        try {
            Write-Host "Fetching $url"
            $res = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 30
            if ($null -ne $res.RawContentStream -and $res.RawContentStream.Length -gt 0) {
                $ms = [IO.MemoryStream]::new()
                try {
                    $res.RawContentStream.Position = 0
                    $res.RawContentStream.CopyTo($ms)
                    return $utf8NoBom.GetString($ms.ToArray())
                } finally {
                    $ms.Dispose()
                }
            }
            if ($res.Content -is [byte[]]) { return $utf8NoBom.GetString($res.Content) }
            return [string]$res.Content
        } catch {
            if ($attempt -eq 3) { throw }
            Start-Sleep -Seconds (2 * $attempt)
        }
    }
}

function Add-CustomTiles {
    param([xml]$Doc, [string[]]$Custom, [string]$Theme)

    $vb = ($Doc.DocumentElement.GetAttribute('viewBox') -split '\s+') | Where-Object { $_ -ne '' }
    if ($vb.Count -ne 4 -or [int]$vb[3] -ne 256) {
        throw "Unexpected skillicons viewBox: '$($Doc.DocumentElement.GetAttribute('viewBox'))'"
    }
    $width = [int]$vb[2]
    $ns = $Doc.DocumentElement.NamespaceURI

    $x = $width + 44
    foreach ($name in $Custom) {
        $path = Join-Path $assets "icon-$name-$Theme.svg"
        if (-not (Test-Path -LiteralPath $path)) { throw "Missing custom icon: $path" }
        $raw = [IO.File]::ReadAllText($path, $utf8NoBom)
        if ([string]::IsNullOrWhiteSpace($raw)) { throw "Empty icon file: $path" }
        $tileDoc = Read-SvgXml -Text $raw

        $g = $Doc.CreateElement('g', $ns)
        $g.SetAttribute('transform', "translate($x, 0)")
        [void]$g.AppendChild($Doc.ImportNode($tileDoc.DocumentElement, $true))
        [void]$Doc.DocumentElement.AppendChild($g)
        $x += 300
    }

    $newWidth = $width + 300 * $Custom.Count
    $Doc.DocumentElement.SetAttribute('width', [string]::Format([cultureinfo]::InvariantCulture, '{0}', $newWidth * 48 / 256))
    $Doc.DocumentElement.SetAttribute('height', '48')
    $Doc.DocumentElement.SetAttribute('viewBox', "0 0 $newWidth 256")
    return $Doc
}

if ($MyInvocation.InvocationName -ne '.') {
    $outputs = @()
    foreach ($cat in $categories) {
        foreach ($theme in @('dark', 'light')) {
            $raw = Get-SkilliconsStrip -Icons $cat.icons -Theme $theme
            $doc = Read-SvgXml -Text $raw
            if ($cat.custom.Count -gt 0) {
                $doc = Add-CustomTiles -Doc $doc -Custom $cat.custom -Theme $theme
            }

            $content = ($doc.OuterXml -replace "\r\n?", "`n").TrimEnd("`n") + "`n"
            $out = Join-Path $assets "stack-$($cat.name)-$theme.svg"
            $outputs += @{ Path = $out; Content = $content }
        }
    }

    foreach ($item in $outputs) {
        [IO.File]::WriteAllText($item.Path, $item.Content, $utf8NoBom)
        $kb = '{0:N1}' -f ((Get-Item -LiteralPath $item.Path).Length / 1KB)
        Write-Host "Wrote $($item.Path) ($kb KB)"
    }
}
