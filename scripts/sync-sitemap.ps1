param(
    [string]$Root = '',
    [string]$TouchFiles = '',
    [switch]$ResetDatesFromJson,
    [switch]$Force,
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($Root)) {
    $Root = if ($PSScriptRoot) { Split-Path -Parent $PSScriptRoot } else { (Get-Location).Path }
}
$utf8 = [System.Text.UTF8Encoding]::new($false)
$baseUrl = 'https://jouleassetvaluers.com/'
$sitemapPath = Join-Path $Root 'sitemap.xml'
$today = [System.DateTimeOffset]::UtcNow.AddMinutes(330).ToString('yyyy-MM-dd')
$touchSet = @($TouchFiles -split ',' | ForEach-Object { $_.Trim() } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })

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

function Get-SitemapImageLoc {
    param([string]$Html, [string]$RootDir, [string]$Base)
    $raw = Get-MetaContent -Html $Html -AttrName 'property' -AttrValue 'og:image'
    if ([string]::IsNullOrWhiteSpace($raw) -or -not $raw.StartsWith($Base)) {
        return ''
    }
    $rel = $raw.Substring($Base.Length)
    $rel = ($rel -split '\?')[0]
    $relDecoded = [uri]::UnescapeDataString($rel)
    $webpRel = [regex]::Replace($relDecoded, '\.(jpg|jpeg|png)$', '.webp', 'IgnoreCase')
    $chosenRel = $null
    if ($webpRel -ne $relDecoded -and (Test-Path -LiteralPath (Join-Path $RootDir ($webpRel -replace '/', '\')) -PathType Leaf)) {
        $chosenRel = $webpRel
    } elseif (Test-Path -LiteralPath (Join-Path $RootDir ($relDecoded -replace '/', '\')) -PathType Leaf) {
        $chosenRel = $relDecoded
    }
    if (-not $chosenRel) { return '' }
    $encoded = (($chosenRel -split '/') | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/'
    return $Base + $encoded
}

# Parse existing sitemap.xml to preserve curated metadata and relative ordering
$existingMeta = @{}
$existingIndex = @{}
if (Test-Path -LiteralPath $sitemapPath) {
    $smRaw = [System.IO.File]::ReadAllText($sitemapPath, $utf8)
    $idx = 0
    foreach ($m in [regex]::Matches($smRaw, '(?s)<url>\s*<loc>(.*?)</loc>(.*?)</url>')) {
        $loc = $m.Groups[1].Value.Trim()
        $inner = $m.Groups[2].Value
        $lastmod = ([regex]::Match($inner, '<lastmod>(.*?)</lastmod>')).Groups[1].Value.Trim()
        $changefreq = ([regex]::Match($inner, '<changefreq>(.*?)</changefreq>')).Groups[1].Value.Trim()
        $priority = ([regex]::Match($inner, '<priority>(.*?)</priority>')).Groups[1].Value.Trim()
        $slug = $loc -replace [regex]::Escape($baseUrl), ''
        if ([string]::IsNullOrWhiteSpace($slug)) { $slug = 'index.html' }
        $existingMeta[$slug] = @{
            lastmod    = $lastmod
            changefreq = $changefreq
            priority   = $priority
        }
        if (-not $existingIndex.ContainsKey($slug)) {
            $existingIndex[$slug] = $idx++
        }
    }
}

$coreSlugs = @('index.html', 'about.html', 'services.html', 'contact.html', 'blog.html')
$legalSlugs = @('sitemap.html', 'privacy-policy.html', 'terms.html')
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
    'functionality-certificate.html'
)

$coreItems = @()
$regionalItems = @()
$serviceItems = @()
$articleItems = @()
$legalItems = @()

$htmlFiles = Get-ChildItem -LiteralPath $Root -Filter '*.html' -File | Sort-Object Name

foreach ($f in $htmlFiles) {
    $name = $f.Name
    $content = [System.IO.File]::ReadAllText($f.FullName, $utf8)

    # Skip explicit noindex pages (e.g. 404.html, thank-you.html)
    $robots = Get-MetaContent -Html $content -AttrName 'name' -AttrValue 'robots'
    if ($robots -match '(?i)\bnoindex\b') {
        continue
    }

    # Skip duplicate aliases whose canonical points to a different URL (e.g. privacy.html -> privacy-policy.html)
    $canonical = Get-CanonicalHref -Html $content
    $expectedLoc = if ($name -eq 'index.html') { $baseUrl } else { "$baseUrl$name" }
    if (-not [string]::IsNullOrWhiteSpace($canonical)) {
        $canNorm = if ($canonical -eq ($baseUrl + 'index.html')) { $baseUrl } else { $canonical }
        if ($canNorm -ne $expectedLoc) {
            continue
        }
    }

    # Resolve lastmod: honest baseline from JSON dates, today for TouchFiles, or preserve valid previous date <= today.
    $prev = $existingMeta[$name]
    $jsonDates = @()
    foreach ($dm in [regex]::Matches($content, '"date(?:Modified|Published)"\s*:\s*"(\d{4}-\d{2}-\d{2})')) {
        $dVal = $dm.Groups[1].Value
        if ($dVal -le $today) {
            $jsonDates += $dVal
        }
    }
    $latestJsonDate = if ($jsonDates.Count -gt 0) { ($jsonDates | Sort-Object -Descending | Select-Object -First 1) } else { $null }
    if ($touchSet -contains $name) {
        $lastmod = $today
    } elseif ($ResetDatesFromJson) {
        if ($latestJsonDate) {
            $lastmod = $latestJsonDate
        } elseif ($name -in @('about.html', 'contact.html', 'privacy-policy.html', 'terms.html', 'sitemap.html')) {
            $lastmod = '2026-12-25'
        } else {
            $mtime = $f.LastWriteTime.ToString('yyyy-MM-dd')
            $lastmod = if ($mtime -le $today) { $mtime } else { $today }
        }
    } elseif ($null -ne $prev -and -not [string]::IsNullOrWhiteSpace($prev.lastmod) -and $prev.lastmod -le $today) {
        $lastmod = $prev.lastmod
        if ($latestJsonDate -and $latestJsonDate -gt $lastmod) {
            $lastmod = $latestJsonDate
        }
    } elseif ($latestJsonDate) {
        $lastmod = $latestJsonDate
    } else {
        $mtime = $f.LastWriteTime.ToString('yyyy-MM-dd')
        $lastmod = if ($mtime -le $today) { $mtime } else { $today }
    }

    $imgLoc = Get-SitemapImageLoc -Html $content -RootDir $Root -Base $baseUrl

    # Determine category & metadata
    $ogType = (Get-MetaContent -Html $content -AttrName 'property' -AttrValue 'og:type').Trim().ToLowerInvariant()
    $hasArticleLd = $content -match '"@type"\s*:\s*"(?:Article|BlogPosting|NewsArticle)"'
    $hasBlogSingleClass = $content -match 'class="[^"]*blog-single'
    $isArticle = ($ogType -eq 'article') -or $hasArticleLd -or $hasBlogSingleClass

    $orderRank = if ($existingIndex.ContainsKey($name)) { [int]$existingIndex[$name] } else { 100000 }

    if ($name -in $coreSlugs) {
        $cf = if ($prev -and $prev.changefreq) { $prev.changefreq } elseif ($name -in @('index.html', 'blog.html')) { 'daily' } else { 'weekly' }
        $pr = if ($prev -and $prev.priority) { $prev.priority } elseif ($name -eq 'index.html') { '1.0' } else { '0.9' }
        $coreItems += [pscustomobject]@{ Name = $name; Loc = $expectedLoc; LastMod = $lastmod; ChangeFreq = $cf; Priority = $pr; Image = $imgLoc; Rank = $orderRank }
    } elseif ($name -match '^chartered-engineer-in-.*\.html$') {
        $cf = if ($prev -and $prev.changefreq) { $prev.changefreq } else { 'weekly' }
        $pr = if ($prev -and $prev.priority) { $prev.priority } else { '0.9' }
        $regionalItems += [pscustomobject]@{ Name = $name; Loc = $expectedLoc; LastMod = $lastmod; ChangeFreq = $cf; Priority = $pr; Image = $imgLoc; Rank = $orderRank }
    } elseif ($name -in $legalSlugs -or $name -match '^(privacy|terms|disclaimer|cookie|sitemap).*\.html$') {
        $cf = if ($prev -and $prev.changefreq) { $prev.changefreq } else { 'monthly' }
        $pr = if ($prev -and $prev.priority) { $prev.priority } else { '0.5' }
        $legalItems += [pscustomobject]@{ Name = $name; Loc = $expectedLoc; LastMod = $lastmod; ChangeFreq = $cf; Priority = $pr; Image = $imgLoc; Rank = $orderRank }
    } elseif ($isArticle -and ($name -notin $knownServiceSlugs)) {
        $cf = if ($prev -and $prev.changefreq) { $prev.changefreq } else { 'weekly' }
        $pr = if ($prev -and $prev.priority) { $prev.priority } else { '0.8' }
        $articleItems += [pscustomobject]@{ Name = $name; Loc = $expectedLoc; LastMod = $lastmod; ChangeFreq = $cf; Priority = $pr; Image = $imgLoc; Rank = $orderRank; IsNew = ($null -eq $prev) }
    } else {
        $cf = if ($prev -and $prev.changefreq) { $prev.changefreq } else { 'weekly' }
        $pr = if ($prev -and $prev.priority) { $prev.priority } else { '0.8' }
        $serviceItems += [pscustomobject]@{ Name = $name; Loc = $expectedLoc; LastMod = $lastmod; ChangeFreq = $cf; Priority = $pr; Image = $imgLoc; Rank = $orderRank }
    }
}

$coreItems     = @($coreItems | Sort-Object Rank, Name)
$regionalItems = @($regionalItems | Sort-Object Rank, Name)
$serviceItems  = @($serviceItems | Sort-Object Rank, Name)
$existingArticles = @($articleItems | Where-Object { -not $_.IsNew } | Sort-Object Rank, Name)
$newArticles      = @($articleItems | Where-Object { $_.IsNew } | Sort-Object @{Expression = 'LastMod'; Descending = $true}, Name)
$orderedArticles  = @($newArticles + $existingArticles)
$legalItems    = @($legalItems | Sort-Object Rank, Name)

function Append-SitemapSection {
    param(
        [System.Text.StringBuilder]$Sb,
        [string]$Title,
        [array]$Items
    )
    if ($Items.Count -eq 0) { return }
    $cleanTitle = ($Title -replace '--', '-').Trim()
    $null = $Sb.Append("`n    <!-- =================================================== -->`n")
    $null = $Sb.Append("    <!-- $cleanTitle -->`n")
    $null = $Sb.Append("    <!-- =================================================== -->`n")
    foreach ($it in $Items) {
        $escapedLoc = [System.Security.SecurityElement]::Escape($it.Loc)
        $null = $Sb.Append("    <url>`n")
        $null = $Sb.Append("        <loc>$escapedLoc</loc>`n")
        $null = $Sb.Append("        <lastmod>$($it.LastMod)</lastmod>`n")
        $null = $Sb.Append("        <changefreq>$($it.ChangeFreq)</changefreq>`n")
        $null = $Sb.Append("        <priority>$($it.Priority)</priority>`n")
        if (-not [string]::IsNullOrWhiteSpace($it.Image)) {
            $escapedImg = [System.Security.SecurityElement]::Escape($it.Image)
            $null = $Sb.Append("        <image:image>`n")
            $null = $Sb.Append("            <image:loc>$escapedImg</image:loc>`n")
            $null = $Sb.Append("        </image:image>`n")
        }
        $null = $Sb.Append("    </url>`n")
    }
}

$sb = [System.Text.StringBuilder]::new()
$null = $sb.Append('<?xml version="1.0" encoding="UTF-8"?>' + "`n")
$null = $sb.Append('<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9"' + "`n")
$null = $sb.Append('        xmlns:image="http://www.google.com/schemas/sitemap-image/1.1"' + "`n")
$null = $sb.Append('        xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"' + "`n")
$null = $sb.Append('        xsi:schemaLocation="http://www.sitemaps.org/schemas/sitemap/0.9' + "`n")
$null = $sb.Append('        http://www.sitemaps.org/schemas/sitemap/0.9/sitemap.xsd">' + "`n")

Append-SitemapSection -Sb $sb -Title 'Primary Core Navigation Pages' -Items $coreItems
Append-SitemapSection -Sb $sb -Title 'Major Regional Hub Pages' -Items $regionalItems
Append-SitemapSection -Sb $sb -Title "Core Engineering & Customs Services ($($serviceItems.Count) Services)" -Items $serviceItems
Append-SitemapSection -Sb $sb -Title "Technical Blog Articles & Regulatory Guides ($($orderedArticles.Count) Articles)" -Items $orderedArticles
Append-SitemapSection -Sb $sb -Title 'Informational, Sitemap & Legal Compliance Pages' -Items $legalItems

$null = $sb.Append("</urlset>`n")
$newXmlText = $sb.ToString()

# Validate well-formed XML before writing
$null = [xml]$newXmlText

$totalUrls = $coreItems.Count + $regionalItems.Count + $serviceItems.Count + $orderedArticles.Count + $legalItems.Count

$shouldWrite = $Force -or (-not (Test-Path -LiteralPath $sitemapPath))
if (-not $shouldWrite) {
    $currentRaw = [System.IO.File]::ReadAllText($sitemapPath, $utf8)
    $normNew = ($newXmlText -replace '\r?\n', "`n").TrimEnd("`n")
    $normCur = ($currentRaw -replace '\r?\n', "`n").TrimEnd("`n")
    if ($normNew -ne $normCur) {
        $shouldWrite = $true
    }
}

if ($shouldWrite) {
    [System.IO.File]::WriteAllText($sitemapPath, $newXmlText, $utf8)
    if (-not $Quiet) {
        Write-Output "Updated sitemap.xml: totalUrls=$totalUrls (core=$($coreItems.Count), regional=$($regionalItems.Count), services=$($serviceItems.Count), articles=$($orderedArticles.Count), legal=$($legalItems.Count))"
    }
} else {
    if (-not $Quiet) {
        Write-Output "sitemap.xml already up to date: totalUrls=$totalUrls"
    }
}
