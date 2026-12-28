<?php
/**
 * Dynamic XML Sitemap Generator for Joule Asset Valuers
 * Automatically reflects any new HTML pages or blog articles uploaded to the server
 * while preserving curated ordering and metadata from baseline sitemap.xml,
 * supporting Google Image Sitemap extensions and conditional 304 HTTP caching.
 */

declare(strict_types=1);

$baseUrl = 'https://jouleassetvaluers.com/';
$rootDir = __DIR__;
$sitemapXmlPath = $rootDir . '/sitemap.xml';
$today = gmdate('Y-m-d', time() + 19800);

function extractMetaContent(string $html, string $attrName, string $attrValue): string
{
    if (!preg_match_all('/<meta\b[^>]+>/i', $html, $tags)) {
        return '';
    }
    foreach ($tags[0] as $tag) {
        if (preg_match('/\b' . preg_quote($attrName, '/') . '\s*=\s*(?:"' . preg_quote($attrValue, '/') . '"|\'' . preg_quote($attrValue, '/') . '\')/i', $tag)) {
            if (preg_match('/\bcontent\s*=\s*(?:"([^"]*)"|\'([^\']*)\')/i', $tag, $cm)) {
                return trim($cm[1] !== '' ? $cm[1] : ($cm[2] ?? ''));
            }
        }
    }
    return '';
}

function extractCanonicalHref(string $html): string
{
    if (!preg_match_all('/<link\b[^>]+>/i', $html, $tags)) {
        return '';
    }
    foreach ($tags[0] as $tag) {
        if (preg_match('/\brel\s*=\s*(?:"canonical"|\'canonical\')/i', $tag)) {
            if (preg_match('/\bhref\s*=\s*(?:"([^"]*)"|\'([^\']*)\')/i', $tag, $hm)) {
                return trim($hm[1] !== '' ? $hm[1] : ($hm[2] ?? ''));
            }
        }
    }
    return '';
}

function extractSitemapImageLoc(string $html, string $rootDir, string $baseUrl): string
{
    $raw = extractMetaContent($html, 'property', 'og:image');
    if ($raw === '' || strpos($raw, $baseUrl) !== 0) {
        return '';
    }
    $rel = substr($raw, strlen($baseUrl));
    $qPos = strpos($rel, '?');
    if ($qPos !== false) {
        $rel = substr($rel, 0, $qPos);
    }
    $rel = rawurldecode($rel);
    $webpRel = preg_replace('/\.(jpg|jpeg|png)$/i', '.webp', $rel);
    if (is_string($webpRel) && $webpRel !== $rel && is_file($rootDir . '/' . $webpRel)) {
        $encoded = implode('/', array_map('rawurlencode', explode('/', $webpRel)));
        return $baseUrl . $encoded;
    }
    if (is_file($rootDir . '/' . $rel)) {
        $encoded = implode('/', array_map('rawurlencode', explode('/', $rel)));
        return $baseUrl . $encoded;
    }
    return '';
}

$existingMeta = [];
$existingIndex = [];
if (is_file($sitemapXmlPath)) {
    $smRaw = (string)file_get_contents($sitemapXmlPath);
    if (preg_match_all('/<url>\s*<loc>(.*?)<\/loc>(.*?)<\/url>/s', $smRaw, $matches, PREG_SET_ORDER)) {
        $idx = 0;
        foreach ($matches as $m) {
            $loc = trim($m[1]);
            $inner = $m[2];
            preg_match('/<lastmod>(.*?)<\/lastmod>/', $inner, $lm);
            preg_match('/<changefreq>(.*?)<\/changefreq>/', $inner, $cf);
            preg_match('/<priority>(.*?)<\/priority>/', $inner, $pr);
            $slug = strpos($loc, $baseUrl) === 0 ? substr($loc, strlen($baseUrl)) : $loc;
            if ($slug === '') {
                $slug = 'index.html';
            }
            $existingMeta[$slug] = [
                'lastmod'    => isset($lm[1]) ? trim($lm[1]) : '',
                'changefreq' => isset($cf[1]) ? trim($cf[1]) : '',
                'priority'   => isset($pr[1]) ? trim($pr[1]) : '',
            ];
            if (!isset($existingIndex[$slug])) {
                $existingIndex[$slug] = $idx++;
            }
        }
    }
}

$coreSlugs = ['index.html', 'about.html', 'services.html', 'contact.html', 'blog.html'];
$legalSlugs = ['sitemap.html', 'privacy-policy.html', 'terms.html'];
$knownServiceSlugs = [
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
];

$coreItems = [];
$regionalItems = [];
$serviceItems = [];
$articleItems = [];
$legalItems = [];

$htmlFiles = glob($rootDir . '/*.html') ?: [];
sort($htmlFiles, SORT_STRING);
$maxMtime = is_file($sitemapXmlPath) ? min(time(), (int)filemtime($sitemapXmlPath)) : 0;

foreach ($htmlFiles as $filePath) {
    $name = basename($filePath);
    $headChunk = (string)file_get_contents($filePath, false, null, 0, 65536);

    $robots = extractMetaContent($headChunk, 'name', 'robots');
    if ($robots !== '' && preg_match('/\bnoindex\b/i', $robots)) {
        continue;
    }

    $canonical = extractCanonicalHref($headChunk);
    $expectedLoc = ($name === 'index.html') ? $baseUrl : ($baseUrl . $name);
    if ($canonical !== '') {
        $canNorm = ($canonical === $baseUrl . 'index.html') ? $baseUrl : $canonical;
        if ($canNorm !== $expectedLoc) {
            continue;
        }
    }

    $fileMtime = min(time(), (int)filemtime($filePath));
    if ($fileMtime > $maxMtime) {
        $maxMtime = $fileMtime;
    }

    $prev = $existingMeta[$name] ?? null;
    $latestJsonDate = '';
    if (preg_match_all('/"date(?:Modified|Published)"\s*:\s*"(\d{4}-\d{2}-\d{2})/', $headChunk, $dm)) {
        $validDates = array_values(array_filter($dm[1], static function (string $d) use ($today): bool {
            return $d <= $today;
        }));
        if (!empty($validDates)) {
            rsort($validDates);
            $latestJsonDate = $validDates[0];
        }
    }

    if ($prev !== null && $prev['lastmod'] !== '' && $prev['lastmod'] <= $today) {
        $lastmod = $prev['lastmod'];
        if ($latestJsonDate !== '' && $latestJsonDate > $lastmod) {
            $lastmod = $latestJsonDate;
        }
    } elseif ($latestJsonDate !== '') {
        $lastmod = $latestJsonDate;
    } else {
        $mtime = gmdate('Y-m-d', $fileMtime);
        $lastmod = ($mtime <= $today) ? $mtime : $today;
    }

    $imageLoc = extractSitemapImageLoc($headChunk, $rootDir, $baseUrl);

    $ogType = strtolower(extractMetaContent($headChunk, 'property', 'og:type'));
    $hasArticleLd = (bool)preg_match('/"@type"\s*:\s*"(?:Article|BlogPosting|NewsArticle)"/', $headChunk);
    $hasBlogClass = (bool)preg_match('/class="[^"]*blog-single/', $headChunk);
    $isArticle = ($ogType === 'article') || $hasArticleLd || $hasBlogClass;

    $rank = $existingIndex[$name] ?? 100000;

    if (in_array($name, $coreSlugs, true)) {
        $cf = ($prev && $prev['changefreq'] !== '') ? $prev['changefreq'] : (in_array($name, ['index.html', 'blog.html'], true) ? 'daily' : 'weekly');
        $pr = ($prev && $prev['priority'] !== '') ? $prev['priority'] : ($name === 'index.html' ? '1.0' : '0.9');
        $coreItems[] = ['name' => $name, 'loc' => $expectedLoc, 'lastmod' => $lastmod, 'changefreq' => $cf, 'priority' => $pr, 'image' => $imageLoc, 'rank' => $rank];
    } elseif (preg_match('/^chartered-engineer-in-.*\.html$/', $name)) {
        $cf = ($prev && $prev['changefreq'] !== '') ? $prev['changefreq'] : 'weekly';
        $pr = ($prev && $prev['priority'] !== '') ? $prev['priority'] : '0.9';
        $regionalItems[] = ['name' => $name, 'loc' => $expectedLoc, 'lastmod' => $lastmod, 'changefreq' => $cf, 'priority' => $pr, 'image' => $imageLoc, 'rank' => $rank];
    } elseif (in_array($name, $legalSlugs, true) || preg_match('/^(privacy|terms|disclaimer|cookie|sitemap).*\.html$/', $name)) {
        $cf = ($prev && $prev['changefreq'] !== '') ? $prev['changefreq'] : 'monthly';
        $pr = ($prev && $prev['priority'] !== '') ? $prev['priority'] : '0.5';
        $legalItems[] = ['name' => $name, 'loc' => $expectedLoc, 'lastmod' => $lastmod, 'changefreq' => $cf, 'priority' => $pr, 'image' => $imageLoc, 'rank' => $rank];
    } elseif ($isArticle && !in_array($name, $knownServiceSlugs, true)) {
        $cf = ($prev && $prev['changefreq'] !== '') ? $prev['changefreq'] : 'weekly';
        $pr = ($prev && $prev['priority'] !== '') ? $prev['priority'] : '0.8';
        $articleItems[] = ['name' => $name, 'loc' => $expectedLoc, 'lastmod' => $lastmod, 'changefreq' => $cf, 'priority' => $pr, 'image' => $imageLoc, 'rank' => $rank, 'isNew' => ($prev === null)];
    } else {
        $cf = ($prev && $prev['changefreq'] !== '') ? $prev['changefreq'] : 'weekly';
        $pr = ($prev && $prev['priority'] !== '') ? $prev['priority'] : '0.8';
        $serviceItems[] = ['name' => $name, 'loc' => $expectedLoc, 'lastmod' => $lastmod, 'changefreq' => $cf, 'priority' => $pr, 'image' => $imageLoc, 'rank' => $rank];
    }
}

$sortByRank = static function (array $a, array $b): int {
    return ($a['rank'] <=> $b['rank']) ?: strcmp($a['name'], $b['name']);
};

usort($coreItems, $sortByRank);
usort($regionalItems, $sortByRank);
usort($serviceItems, $sortByRank);
usort($legalItems, $sortByRank);

$newArticles = array_values(array_filter($articleItems, static function (array $it): bool { return $it['isNew']; }));
$oldArticles = array_values(array_filter($articleItems, static function (array $it): bool { return !$it['isNew']; }));
usort($newArticles, static function (array $a, array $b): int {
    return strcmp($b['lastmod'], $a['lastmod']) ?: strcmp($a['name'], $b['name']);
});
usort($oldArticles, $sortByRank);
$orderedArticles = array_merge($newArticles, $oldArticles);

ob_start();
echo '<?xml version="1.0" encoding="UTF-8"?>' . "\n";
echo '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9"' . "\n";
echo '        xmlns:image="http://www.google.com/schemas/sitemap-image/1.1"' . "\n";
echo '        xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"' . "\n";
echo '        xsi:schemaLocation="http://www.sitemaps.org/schemas/sitemap/0.9' . "\n";
echo '        http://www.sitemaps.org/schemas/sitemap/0.9/sitemap.xsd">' . "\n";

$sections = [
    ['Primary Core Navigation Pages', $coreItems],
    ['Major Regional Hub Pages', $regionalItems],
    ['Core Engineering & Customs Services (' . count($serviceItems) . ' Services)', $serviceItems],
    ['Technical Blog Articles & Regulatory Guides (' . count($orderedArticles) . ' Articles)', $orderedArticles],
    ['Informational, Sitemap & Legal Compliance Pages', $legalItems],
];

foreach ($sections as [$title, $items]) {
    if (empty($items)) {
        continue;
    }
    echo "\n    <!-- =================================================== -->\n";
    echo '    <!-- ' . str_replace('--', '-', $title) . " -->\n";
    echo "    <!-- =================================================== -->\n";
    foreach ($items as $it) {
        echo "    <url>\n";
        echo '        <loc>' . htmlspecialchars($it['loc'], ENT_XML1 | ENT_QUOTES, 'UTF-8') . "</loc>\n";
        echo '        <lastmod>' . htmlspecialchars($it['lastmod'], ENT_XML1 | ENT_QUOTES, 'UTF-8') . "</lastmod>\n";
        echo '        <changefreq>' . htmlspecialchars($it['changefreq'], ENT_XML1 | ENT_QUOTES, 'UTF-8') . "</changefreq>\n";
        echo '        <priority>' . htmlspecialchars($it['priority'], ENT_XML1 | ENT_QUOTES, 'UTF-8') . "</priority>\n";
        if (!empty($it['image'])) {
            echo "        <image:image>\n";
            echo '            <image:loc>' . htmlspecialchars($it['image'], ENT_XML1 | ENT_QUOTES, 'UTF-8') . "</image:loc>\n";
            echo "        </image:image>\n";
        }
        echo "    </url>\n";
    }
}

echo "</urlset>\n";
$xmlOutput = (string)ob_get_clean();

if ($maxMtime <= 0) {
    $maxMtime = time();
}
$etag = '"' . md5($xmlOutput) . '"';
$lastModifiedGmt = gmdate('D, d M Y H:i:s', $maxMtime) . ' GMT';

if (PHP_SAPI !== 'cli') {
    $ifNoneMatch = isset($_SERVER['HTTP_IF_NONE_MATCH']) ? trim((string)$_SERVER['HTTP_IF_NONE_MATCH']) : '';
    $ifModSince  = isset($_SERVER['HTTP_IF_MODIFIED_SINCE']) ? trim((string)$_SERVER['HTTP_IF_MODIFIED_SINCE']) : '';

    $etagMatch = false;
    if ($ifNoneMatch !== '') {
        $cleanInm = preg_replace('/^W\//', '', $ifNoneMatch);
        $etagMatch = ($cleanInm === $etag || $ifNoneMatch === $etag || $ifNoneMatch === '*');
    }
    $modMatch = false;
    if ($ifModSince !== '') {
        $imsTs = strtotime($ifModSince);
        if ($imsTs !== false && $maxMtime <= $imsTs) {
            $modMatch = true;
        }
    }

    if ($etagMatch || ($ifNoneMatch === '' && $modMatch)) {
        http_response_code(304);
        header('Cache-Control: public, max-age=1800, must-revalidate');
        header('ETag: ' . $etag);
        header('Last-Modified: ' . $lastModifiedGmt);
        exit;
    }

    header('Content-Type: application/xml; charset=utf-8');
    header('Cache-Control: public, max-age=1800, must-revalidate');
    header('ETag: ' . $etag);
    header('Last-Modified: ' . $lastModifiedGmt);
    header('Content-Length: ' . strlen($xmlOutput));
}

echo $xmlOutput;
