param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
$utf8 = [System.Text.UTF8Encoding]::new($false)
# Compute current date in IST (Asia/Kolkata, UTC+05:30) consistently across Windows & GitHub Linux runners
$todayIst = [System.DateTimeOffset]::UtcNow.AddMinutes(330).ToString('yyyy-MM-dd')

$liveRobots = 'index, follow, max-snippet:-1, max-image-preview:large, max-video-preview:-1'
$upcomingRobots = 'noindex, nofollow'

$upcomingList = @()
$liveCount = 0
$updatedFiles = @()

foreach ($f in (Get-ChildItem -LiteralPath $Root -Filter '*.html' -File | Sort-Object Name)) {
    $c = [System.IO.File]::ReadAllText($f.FullName, $utf8)
    if ($c -notmatch '<meta\s+property="og:type"\s+content="article"') {
        continue
    }

    $dpMatch = [regex]::Match($c, '"datePublished"\s*:\s*"(\d{4}-\d{2}-\d{2})')
    if (-not $dpMatch.Success) {
        continue
    }

    $datePub = $dpMatch.Groups[1].Value
    $isUpcoming = ($datePub -gt $todayIst)
    $targetContent = if ($isUpcoming) { $upcomingRobots } else { $liveRobots }

    if ($isUpcoming) { $upcomingList += "$($f.Name) ($datePub)" } else { $liveCount++ }

    $orig = $c
    foreach ($metaName in @('robots', 'googlebot', 'bingbot')) {
        $pattern = "(?i)(<meta\s+name=`"$metaName`"\s+content=`")([^`"]*)(`"\s*>)"
        if ([regex]::IsMatch($c, $pattern)) {
            $c = [regex]::Replace($c, $pattern, {
                param($m)
                $curVal = $m.Groups[2].Value
                if ($isUpcoming) {
                    return $m.Groups[1].Value + $upcomingRobots + $m.Groups[3].Value
                } elseif ($curVal -match '(?i)\bnoindex\b') {
                    return $m.Groups[1].Value + $liveRobots + $m.Groups[3].Value
                } else {
                    return $m.Value
                }
            })
        }
    }

    if ($c -ne $orig) {
        [System.IO.File]::WriteAllText($f.FullName, $c, $utf8)
        $updatedFiles += $f.Name
    }
}

if (-not $Quiet) {
    Write-Output "IST Date: $todayIst | Live Blogs: $liveCount | Upcoming (noindex, nofollow): $($upcomingList.Count) [$($upcomingList -join ', ')] | Updated: $($updatedFiles.Count) [$($updatedFiles -join ', ')]"
}
