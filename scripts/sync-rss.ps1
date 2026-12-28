param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [switch]$Force,
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
$utf8 = [System.Text.UTF8Encoding]::new($false)
$baseUrl = 'https://jouleassetvaluers.com/'
$rssPath = Join-Path $Root 'rss.xml'
$today = [System.DateTimeOffset]::UtcNow.AddMinutes(330).ToString('yyyy-MM-dd')

function Get-MetaContent {
    param([string]$Html, [string]$AttrName, [string]$AttrValue)
    foreach ($tag in [regex]::Matches($Html, '(?is)<meta\b[^>]+>')) {
        $v = $tag.Value
        if ($v -match "(?i)\b$AttrName\s*=\s*[`"']$([regex]::Escape($AttrValue))[`"']") {
            $cm = [regex]::Match($v, '(?is)\bcontent\s*=\s*(?:"([^"]*)"|''([^'']*)'')')
            if ($cm.Success) {
                return $(if ($cm.Groups[1].Success) { $cm.Groups[1].Value } else { $cm.Groups[2].Value })
            }
        }
    }
    return ''
}

function Get-CanonicalHref {
    param([string]$Html)
    foreach ($tag in [regex]::Matches($Html, '(?is)<link\b[^>]+>')) {
        $v = $tag.Value
        if ($v -match '(?i)\brel\s*=\s*["'']canonical["'']') {
            $hm = [regex]::Match($v, '(?is)\bhref\s*=\s*(?:"([^"]*)"|''([^'']*)'')')
            if ($hm.Success) {
                return $(if ($hm.Groups[1].Success) { $hm.Groups[1].Value } else { $hm.Groups[2].Value }).Trim()
            }
        }
    }
    return ''
}

function Resolve-RssImage {
    param([string]$Html, [string]$RootDir, [string]$Base)
    $raw = Get-MetaContent -Html $Html -AttrName 'property' -AttrValue 'og:image'
    if ([string]::IsNullOrWhiteSpace($raw) -or -not $raw.StartsWith($Base)) {
        return $null
    }
    $rel = ($raw.Substring($Base.Length) -split '\?')[0]
    $relDecoded = [uri]::UnescapeDataString($rel)
    $webpRel = [regex]::Replace($relDecoded, '\.(jpg|jpeg|png)$', '.webp', 'IgnoreCase')
    $chosenRel = $null
    if ($webpRel -ne $relDecoded -and (Test-Path -LiteralPath (Join-Path $RootDir ($webpRel -replace '/', '\')) -PathType Leaf)) {
        $chosenRel = $webpRel
    } elseif (Test-Path -LiteralPath (Join-Path $RootDir ($relDecoded -replace '/', '\')) -PathType Leaf) {
        $chosenRel = $relDecoded
    }
    if (-not $chosenRel) { return $null }
    $diskFile = Get-Item -LiteralPath (Join-Path $RootDir ($chosenRel -replace '/', '\'))
    $mime = switch -Regex ($chosenRel.ToLowerInvariant()) {
        '\.webp$' { 'image/webp'; break }
        '\.png$'  { 'image/png'; break }
        default   { 'image/jpeg' }
    }
    $encoded = (($chosenRel -split '/') | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/'
    return [pscustomobject]@{
        Url    = $Base + $encoded
        Length = $diskFile.Length
        Mime   = $mime
    }
}

$knownServiceSlugs = @(
    'chartered-engineer-service-for-customs.html',
    'used-machinery-survey-valuation.html',
    'epcg-advance-authorisation-certificate.html',
    'installation-nexus-certificate.html',
    'dredgers-vessel-survey-valuation.html',
    'import-metal-scrap-radiation-testing.html',
    'sez-certification.html',
    'factory-plants-stability-certificates.html',
    'third-party-damage-survey.html',
    'insurance-survey.html',
    'empty-container-inspection.html',
    'ucc-disposal-cargo-certification.html',
    'pan-certification.html',
    'functionality-certificate.html',
    'chartered-engineer-in-chennai.html',
    'chartered-engineer-in-bangalore.html',
    'chartered-engineer-in-kochi.html',
    'chartered-engineer-in-tuticorin.html',
    'index.html',
    'about.html',
    'services.html',
    'blog.html',
    'contact.html',
    'sitemap.html',
    'privacy-policy.html',
    'terms.html'
)

$items = @()
foreach ($f in (Get-ChildItem -LiteralPath $Root -Filter '*.html' -File | Sort-Object Name)) {
    $name = $f.Name
    if ($name -in $knownServiceSlugs) { continue }
    $c = [System.IO.File]::ReadAllText($f.FullName, $utf8)

    $robots = Get-MetaContent -Html $c -AttrName 'name' -AttrValue 'robots'
    if ($robots -match '(?i)\bnoindex\b') { continue }

    $canonical = Get-CanonicalHref -Html $c
    $expectedLoc = "$baseUrl$name"
    if (-not [string]::IsNullOrWhiteSpace($canonical) -and $canonical -ne $expectedLoc) { continue }

    $ogType = (Get-MetaContent -Html $c -AttrName 'property' -AttrValue 'og:type').Trim().ToLowerInvariant()
    $hasArticleLd = $c -match '"@type"\s*:\s*"(?:Article|BlogPosting|NewsArticle)"'
    $isArticle = ($ogType -eq 'article') -or $hasArticleLd -or ($c -match 'class="[^"]*blog-single')
    if (-not $isArticle) { continue }

    $titleRaw = Get-MetaContent -Html $c -AttrName 'property' -AttrValue 'og:title'
    if ([string]::IsNullOrWhiteSpace($titleRaw)) {
        $tm = [regex]::Match($c, '(?is)<title>([\s\S]*?)</title>')
        if ($tm.Success) { $titleRaw = $tm.Groups[1].Value }
    }
    $title = [System.Net.WebUtility]::HtmlDecode(($titleRaw -replace '\s*\|\s*Joule Asset Valuers.*$', '' -replace '\s+', ' ').Trim())
    if ([string]::IsNullOrWhiteSpace($title)) { $title = $name }

    $descRaw = Get-MetaContent -Html $c -AttrName 'name' -AttrValue 'description'
    $desc = [System.Net.WebUtility]::HtmlDecode(($descRaw -replace '\s+', ' ').Trim())

    $dpM = [regex]::Match($c, '"datePublished"\s*:\s*"(\d{4}-\d{2}-\d{2})')
    $dateStr = if ($dpM.Success -and $dpM.Groups[1].Value -le $today) { $dpM.Groups[1].Value } else { $today }
    $dtOffset = [System.DateTimeOffset]::ParseExact("$dateStr 09:00:00 +05:30", 'yyyy-MM-dd HH:mm:ss zzz', [System.Globalization.CultureInfo]::InvariantCulture)
    $pubRfc = $dtOffset.ToString('ddd, dd MMM yyyy HH:mm:ss zzz', [System.Globalization.CultureInfo]::InvariantCulture).Replace('+05:30', '+0530')

    $img = Resolve-RssImage -Html $c -RootDir $Root -Base $baseUrl

    $items += [pscustomobject]@{
        Slug    = $name
        Title   = $title
        Link    = $expectedLoc
        Desc    = $desc
        DateStr = $dateStr
        PubRfc  = $pubRfc
        Image   = $img
    }
}

$items = @($items | Sort-Object @{Expression = 'DateStr'; Descending = $true}, Slug)
$lastBuildDate = if ($items.Count -gt 0) { $items[0].PubRfc } else { ([System.DateTimeOffset]::UtcNow.AddMinutes(330)).ToString('ddd, dd MMM yyyy HH:mm:ss +0530', [System.Globalization.CultureInfo]::InvariantCulture) }

$sb = [System.Text.StringBuilder]::new()
$null = $sb.Append('<?xml version="1.0" encoding="UTF-8"?>' + "`n")
$null = $sb.Append('<rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom" xmlns:dc="http://purl.org/dc/elements/1.1/">' + "`n")
$null = $sb.Append("  <channel>`n")
$null = $sb.Append("    <title>Joule Asset Valuers - Technical Insights &amp; Regulatory Guides</title>`n")
$null = $sb.Append("    <link>https://jouleassetvaluers.com/blog.html</link>`n")
$null = $sb.Append("    <description>Technical articles, Chartered Engineer inspection checklists, Customs valuation guides, EPCG/SEZ compliance insights, and marine survey updates from Joule Asset Valuers, Chennai.</description>`n")
$null = $sb.Append("    <language>en-in</language>`n")
$null = $sb.Append("    <lastBuildDate>$lastBuildDate</lastBuildDate>`n")
$null = $sb.Append('    <atom:link href="https://jouleassetvaluers.com/rss.xml" rel="self" type="application/rss+xml" />' + "`n")

foreach ($it in $items) {
    $escTitle = [System.Security.SecurityElement]::Escape($it.Title)
    $escLink  = [System.Security.SecurityElement]::Escape($it.Link)
    $escDesc  = [System.Security.SecurityElement]::Escape($it.Desc)
    $null = $sb.Append("    <item>`n")
    $null = $sb.Append("      <title>$escTitle</title>`n")
    $null = $sb.Append("      <link>$escLink</link>`n")
    $null = $sb.Append("      <guid isPermaLink=`"true`">$escLink</guid>`n")
    $null = $sb.Append("      <pubDate>$($it.PubRfc)</pubDate>`n")
    $null = $sb.Append("      <dc:creator>Joule Asset Valuers</dc:creator>`n")
    if ($escDesc) {
        $null = $sb.Append("      <description>$escDesc</description>`n")
    }
    if ($null -ne $it.Image) {
        $escImg = [System.Security.SecurityElement]::Escape($it.Image.Url)
        $null = $sb.Append("      <enclosure url=`"$escImg`" length=`"$($it.Image.Length)`" type=`"$($it.Image.Mime)`" />`n")
    }
    $null = $sb.Append("    </item>`n")
}

$null = $sb.Append("  </channel>`n</rss>`n")
$rssXml = $sb.ToString()
$null = [xml]$rssXml

$shouldWrite = $Force -or (-not (Test-Path -LiteralPath $rssPath))
if (-not $shouldWrite) {
    $curRaw = [System.IO.File]::ReadAllText($rssPath, $utf8)
    if ((($curRaw -replace '\r?\n', "`n").TrimEnd("`n")) -ne (($rssXml -replace '\r?\n', "`n").TrimEnd("`n"))) {
        $shouldWrite = $true
    }
}

if ($shouldWrite) {
    [System.IO.File]::WriteAllText($rssPath, $rssXml, $utf8)
    if (-not $Quiet) { Write-Output "Updated rss.xml: items=$($items.Count)" }
} else {
    if (-not $Quiet) { Write-Output "rss.xml already up to date: items=$($items.Count)" }
}
