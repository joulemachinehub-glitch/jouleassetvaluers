param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
$utf8 = [System.Text.UTF8Encoding]::new($false)
$baseUrl = 'https://jouleassetvaluers.com/'
$htmlSitemapPath = Join-Path $Root 'sitemap.html'

if (-not (Test-Path -LiteralPath $htmlSitemapPath)) {
    throw "sitemap.html not found at $htmlSitemapPath"
}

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

function Get-PageDisplayLabel {
    param([string]$Html, [string]$FallbackSlug)
    $h1m = [regex]::Match($Html, '(?is)<h1[^>]*>([\s\S]*?)</h1>')
    if ($h1m.Success) {
        $txt = ($h1m.Groups[1].Value -replace '<[^>]+>', '' -replace '\s+', ' ').Trim()
        if (-not [string]::IsNullOrWhiteSpace($txt)) { return [System.Net.WebUtility]::HtmlDecode($txt) }
    }
    $tm = [regex]::Match($Html, '(?is)<title>([\s\S]*?)</title>')
    if ($tm.Success) {
        $txt = ($tm.Groups[1].Value -replace '\s*\|\s*Joule Asset Valuers.*$', '' -replace '\s+', ' ').Trim()
        if (-not [string]::IsNullOrWhiteSpace($txt)) { return [System.Net.WebUtility]::HtmlDecode($txt) }
    }
    return $FallbackSlug
}

$curHtml = [System.IO.File]::ReadAllText($htmlSitemapPath, $utf8)

# Preserve existing curated labels and ordering in sitemap.html
$existingLabels = @{}
$existingArticleOrder = @{}
$artGridM = [regex]::Match($curHtml, '(?s)<div class="sitemap-articles-grid">\s*(.*?)\s*</div>\s*</div>')
if ($artGridM.Success) {
    $idx = 0
    foreach ($m in [regex]::Matches($artGridM.Groups[1].Value, '<a href="([^"]+)" class="sitemap-link">\s*<span class="sitemap-link-num">\d+\.</span>\s*<span>(.*?)</span>\s*</a>')) {
        $slug = $m.Groups[1].Value.Trim()
        $existingLabels[$slug] = $m.Groups[2].Value.Trim()
        if (-not $existingArticleOrder.ContainsKey($slug)) { $existingArticleOrder[$slug] = $idx++ }
    }
}

$svcGridM = [regex]::Match($curHtml, '(?s)<div class="sitemap-services-grid">\s*(.*?)\s*</div>')
$existingServiceOrder = @{}
if ($svcGridM.Success) {
    $idx = 0
    foreach ($m in [regex]::Matches($svcGridM.Groups[1].Value, '<a href="([^"]+)" class="sitemap-link">\s*<span class="sitemap-link-num">\d+\.</span>\s*<span>(.*?)</span>\s*</a>')) {
        $slug = $m.Groups[1].Value.Trim()
        if (-not $existingLabels.ContainsKey($slug)) { $existingLabels[$slug] = $m.Groups[2].Value.Trim() }
        if (-not $existingServiceOrder.ContainsKey($slug)) { $existingServiceOrder[$slug] = $idx++ }
    }
}

$coreSlugs = @('index.html', 'about.html', 'services.html', 'blog.html', 'contact.html', 'privacy-policy.html', 'terms.html', 'sitemap.html')
$knownServiceSlugs = @(
    'chartered-engineer-service-for-customs.html',
    'ucc-disposal-cargo-certification.html',
    'used-machinery-survey-valuation.html',
    'plant-machinery-valuation-services-chennai.html',
    'dredgers-vessel-survey-valuation.html',
    'installation-nexus-certificate.html',
    'sez-certification.html',
    'third-party-damage-survey.html',
    'epcg-advance-authorisation-certificate.html',
    'empty-container-inspection.html',
    'factory-plants-stability-certificates.html',
    'import-metal-scrap-radiation-testing.html',
    'pan-certification.html',
    'insurance-survey.html',
    'functionality-certificate.html'
)

$regionalPages = @()
$servicePages = @()
$articlePages = @()

$htmlFiles = Get-ChildItem -LiteralPath $Root -Filter '*.html' -File | Sort-Object Name
foreach ($f in $htmlFiles) {
    $name = $f.Name
    $content = [System.IO.File]::ReadAllText($f.FullName, $utf8)

    $robots = Get-MetaContent -Html $content -AttrName 'name' -AttrValue 'robots'
    if ($robots -match '(?i)\bnoindex\b') { continue }

    $canonical = Get-CanonicalHref -Html $content
    $expectedLoc = if ($name -eq 'index.html') { $baseUrl } else { "$baseUrl$name" }
    if (-not [string]::IsNullOrWhiteSpace($canonical)) {
        $canNorm = if ($canonical -eq ($baseUrl + 'index.html')) { $baseUrl } else { $canonical }
        if ($canNorm -ne $expectedLoc) { continue }
    }

    if ($name -in $coreSlugs) { continue }

    $label = if ($existingLabels.ContainsKey($name)) {
        $existingLabels[$name]
    } else {
        [System.Net.WebUtility]::HtmlEncode((Get-PageDisplayLabel -Html $content -FallbackSlug $name))
    }

    $ogType = (Get-MetaContent -Html $content -AttrName 'property' -AttrValue 'og:type').Trim().ToLowerInvariant()
    $hasArticleLd = $content -match '"@type"\s*:\s*"(?:Article|BlogPosting|NewsArticle)"'
    $isArticle = ($ogType -eq 'article') -or $hasArticleLd -or ($content -match 'class="[^"]*blog-single')
    $dp = ([regex]::Match($content, '"datePublished"\s*:\s*"(\d{4}-\d{2}-\d{2})')).Groups[1].Value

    if ($name -match '^chartered-engineer-in-.*\.html$') {
        $regionalPages += [pscustomobject]@{ Slug = $name; Label = $label }
    } else {
        if ($name -in $knownServiceSlugs -or -not $isArticle) {
            $svcRank = if ($existingServiceOrder.ContainsKey($name)) { [int]$existingServiceOrder[$name] } else { 10000 }
            $servicePages += [pscustomobject]@{ Slug = $name; Label = $label; Rank = $svcRank }
        }
        if ($isArticle) {
            $artRank = if ($existingArticleOrder.ContainsKey($name)) { [int]$existingArticleOrder[$name] } else { -1 }
            $articlePages += [pscustomobject]@{ Slug = $name; Label = $label; Rank = $artRank; IsNew = ($artRank -lt 0); DatePub = $dp }
        }
    }
}

$servicePages = @($servicePages | Sort-Object Rank, Slug)
$newArticles = @($articlePages | Where-Object { $_.IsNew } | Sort-Object @{Expression = 'DatePub'; Descending = $true}, Slug)
$oldArticles = @($articlePages | Where-Object { -not $_.IsNew } | Sort-Object Rank)
$orderedArticles = @($newArticles + $oldArticles)

# Ensure Main & Regional Pages list includes all core pages including sitemap.html and sitemap.xml, plus any new regional hubs
$newHtml = $curHtml
$mainListMatch = [regex]::Match($newHtml, '(?s)(<h3 class="sitemap-card-title"><i class="fa-solid fa-sitemap"></i> Main &amp; Regional Pages</h3>\s*<ul class="sitemap-list">\s*)(.*?)(\s*</ul>)')
if ($mainListMatch.Success) {
    $desiredMainList = @(
        '                        <li><a href="/" class="sitemap-link"><i class="fa-solid fa-angle-right"></i><span>Home Page</span></a></li>',
        '                        <li><a href="about.html" class="sitemap-link"><i class="fa-solid fa-angle-right"></i><span>About Us</span></a></li>',
        '                        <li><a href="services.html" class="sitemap-link"><i class="fa-solid fa-angle-right"></i><span>Professional Services</span></a></li>',
        '                        <li><a href="blog.html" class="sitemap-link"><i class="fa-solid fa-angle-right"></i><span>Technical Articles &amp; Insights</span></a></li>',
        '                        <li><a href="contact.html" class="sitemap-link"><i class="fa-solid fa-angle-right"></i><span>Contact Us</span></a></li>',
        '                        <li><a href="privacy-policy.html" class="sitemap-link"><i class="fa-solid fa-angle-right"></i><span>Privacy Policy</span></a></li>',
        '                        <li><a href="terms.html" class="sitemap-link"><i class="fa-solid fa-angle-right"></i><span>Terms of Service</span></a></li>',
        '                        <li><a href="sitemap.html" class="sitemap-link"><i class="fa-solid fa-angle-right"></i><span>HTML Sitemap</span></a></li>',
        '                        <li><a href="sitemap.xml" class="sitemap-link"><i class="fa-solid fa-code"></i><span>XML Sitemap</span></a></li>',
        '                        <li><a href="rss.xml" class="sitemap-link"><i class="fa-solid fa-rss"></i><span>RSS Technical Feed</span></a></li>'
    ) -join "`r`n"
    $newHtml = $newHtml.Substring(0, $mainListMatch.Groups[2].Index) + $desiredMainList.TrimStart() + $newHtml.Substring($mainListMatch.Groups[2].Index + $mainListMatch.Groups[2].Length)
}

# Sync Regional Hubs list dynamically so any new regional hub page auto-appears
$regListMatch = [regex]::Match($newHtml, '(?s)(<h4 class="sitemap-subheading"><i class="fa-solid fa-location-dot"></i> Regional Engineering Hubs</h4>\s*<ul class="sitemap-list">\s*)(.*?)(\s*</ul>)')
if ($regListMatch.Success) {
    $regExisting = @{}
    foreach ($rm in [regex]::Matches($regListMatch.Groups[2].Value, 'href="([^"]+)"[^>]*>([\s\S]*?)</a>')) {
        $regExisting[$rm.Groups[1].Value.Trim()] = ($rm.Groups[2].Value.Trim())
    }
    $preferredRegOrder = @('chartered-engineer-in-chennai.html', 'chartered-engineer-in-bangalore.html', 'chartered-engineer-in-kochi.html', 'chartered-engineer-in-tuticorin.html')
    $orderedReg = @()
    foreach ($rs in $preferredRegOrder) {
        $found = $regionalPages | Where-Object { $_.Slug -eq $rs } | Select-Object -First 1
        if ($found) { $orderedReg += $found }
    }
    foreach ($rp in ($regionalPages | Where-Object { $_.Slug -notin $preferredRegOrder })) { $orderedReg += $rp }
    $regLines = foreach ($rp in $orderedReg) {
        if ($regExisting.ContainsKey($rp.Slug)) {
            "                        <li><a href=`"$($rp.Slug)`" class=`"sitemap-link`">$($regExisting[$rp.Slug])</a></li>"
        } else {
            "                        <li><a href=`"$($rp.Slug)`" class=`"sitemap-link`"><i class=`"fa-solid fa-location-dot`"></i><span>$($rp.Label)</span></a></li>"
        }
    }
    $newHtml = $newHtml.Substring(0, $regListMatch.Groups[2].Index) + (($regLines -join "`r`n").TrimStart()) + $newHtml.Substring($regListMatch.Groups[2].Index + $regListMatch.Groups[2].Length)
}

# Sync Official Engineering Services grid
$svcWrapMatch = [regex]::Match($newHtml, '(?s)(Official Professional Engineering Services \()\d+( Services\)</h3>\s*<div class="sitemap-services-grid">\s*)(.*?)(\s*</div>)')
if ($svcWrapMatch.Success) {
    $svcLines = @()
    for ($i = 0; $i -lt $servicePages.Count; $i++) {
        $num = '{0:D2}.' -f ($i + 1)
        $svcLines += "                        <a href=`"$($servicePages[$i].Slug)`" class=`"sitemap-link`"><span class=`"sitemap-link-num`">$num</span><span>$($servicePages[$i].Label)</span></a>"
    }
    $replacement = $svcWrapMatch.Groups[1].Value + $servicePages.Count + $svcWrapMatch.Groups[2].Value + (($svcLines -join "`r`n").TrimStart()) + $svcWrapMatch.Groups[4].Value
    $newHtml = $newHtml.Substring(0, $svcWrapMatch.Index) + $replacement + $newHtml.Substring($svcWrapMatch.Index + $svcWrapMatch.Length)
}

# Sync Technical Articles grid
$artCommentMatch = [regex]::Match($newHtml, '<!-- Full-Width Row: All \d+ Technical Articles & Regulatory Guides -->')
if ($artCommentMatch.Success) {
    $newHtml = $newHtml.Substring(0, $artCommentMatch.Index) + "<!-- Full-Width Row: All $($orderedArticles.Count) Technical Articles & Regulatory Guides -->" + $newHtml.Substring($artCommentMatch.Index + $artCommentMatch.Length)
}
$artWrapMatch = [regex]::Match($newHtml, '(?s)(Technical Articles &amp; Regulatory Guides \(All )\d+( Guides\)</h3>\s*<div class="sitemap-articles-grid">\s*)(.*?)(\s*</div>)')
if ($artWrapMatch.Success) {
    $artLines = @()
    for ($i = 0; $i -lt $orderedArticles.Count; $i++) {
        $num = '{0:D2}.' -f ($i + 1)
        $artLines += "                    <a href=`"$($orderedArticles[$i].Slug)`" class=`"sitemap-link`"><span class=`"sitemap-link-num`">$num</span><span>$($orderedArticles[$i].Label)</span></a>"
    }
    $replacement = $artWrapMatch.Groups[1].Value + $orderedArticles.Count + $artWrapMatch.Groups[2].Value + (($artLines -join "`r`n").TrimStart()) + $artWrapMatch.Groups[4].Value
    $newHtml = $newHtml.Substring(0, $artWrapMatch.Index) + $replacement + $newHtml.Substring($artWrapMatch.Index + $artWrapMatch.Length)
}

$normNew = ($newHtml -replace '\r?\n', "`n").TrimEnd("`n")
$normCur = ($curHtml -replace '\r?\n', "`n").TrimEnd("`n")
if ($normNew -ne $normCur) {
    for ($attempt = 1; $attempt -le 5; $attempt++) {
        try {
            [System.IO.File]::WriteAllText($htmlSitemapPath, $newHtml, $utf8)
            break
        } catch {
            if ($attempt -eq 5) { throw }
            Start-Sleep -Milliseconds 150
        }
    }
    if (-not $Quiet) {
        Write-Output "Updated sitemap.html: core+legal+xml+rss=10, regional=$($regionalPages.Count), services=$($servicePages.Count), articles=$($orderedArticles.Count)"
    }
} else {
    if (-not $Quiet) {
        Write-Output "sitemap.html already up to date: regional=$($regionalPages.Count), services=$($servicePages.Count), articles=$($orderedArticles.Count)"
    }
}
