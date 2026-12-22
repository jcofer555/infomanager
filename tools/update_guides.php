<?php
// Builds guides_data.lua for InfoManager's Guides tab from the HorizonXI wiki (horizonffxi.wiki,
// CC BY-SA 4.0): every page in Category:Guides plus every "<something>/Guide" page (event guides
// like "Starlight Celebration 2026/Guide"), converted to plain text lines.
//
// Usage:  php tools/update_guides.php > guides_data.lua
// Run weekly by .github/workflows/update-data.yml; the addon's "Get the newest guides" button
// downloads the result from GitHub.

declare(strict_types=1);

const API = 'https://horizonffxi.wiki/w/api.php';

function api(array $q): array
{
    $q['format'] = 'json';
    $url = API . '?' . http_build_query($q);
    for ($try = 0; $try < 4; $try++) {
        $ctx = stream_context_create(['http' => ['timeout' => 60, 'header' => "User-Agent: InfoManager-guides/1.0\r\n"]]);
        $body = @file_get_contents($url, false, $ctx);
        if ($body !== false) {
            $j = json_decode($body, true);
            if (is_array($j)) return $j;
        }
        sleep(2 + $try * 3);
    }
    fwrite(STDERR, "API request failed: $url\n");
    exit(1);
}

// ----- which pages -----
$titles = [];
$cont = [];
do {
    $r = api(['action' => 'query', 'list' => 'categorymembers', 'cmtitle' => 'Category:Guides', 'cmlimit' => 500, 'cmnamespace' => 0] + $cont);
    foreach ($r['query']['categorymembers'] ?? [] as $m) $titles[$m['title']] = true;
    $cont = $r['continue'] ?? [];
} while ($cont);
$cont = [];
do {
    $r = api(['action' => 'query', 'list' => 'allpages', 'apnamespace' => 0, 'aplimit' => 500, 'apfilterredir' => 'nonredirects'] + $cont);
    foreach ($r['query']['allpages'] ?? [] as $p) {
        if (preg_match('~/Guide$~', $p['title'])) $titles[$p['title']] = true;
    }
    $cont = $r['continue'] ?? [];
} while ($cont);
$titles = array_keys($titles);
sort($titles, SORT_NATURAL | SORT_FLAG_CASE);

// ----- groups -----
function groupOf(string $t): string
{
    $rules = [
        'Events' => '~/Guide$|Festival|Celebration|Egg|Goldfish|Sunbreeze|Starlight~i',
        'Crafting' => '~Alchemy|Cooking|Smithing|Crafting|Desynth|Guildworker|Guild Points|Woodworking|Clothcraft|Leathercraft|Bonecraft|Goldsmithing~i',
        'Fishing and clamming' => '~Fish|Clamming~i',
        'Equipment' => '~Equipment|gear|Coffer|Chest|Moghancement|Latent~i',
        'Jobs' => '~Mage|Ninja|Beastmaster|BST|THF|Thief|Dark Knight|Summoner|Monk|Puppetmaster|BLU|Wyvern|Shattering Stars|Healing|Blood Pact|Parry|Kit(e|ing)|Manaburn~i',
        'Macros' => '~Macro~i',
        'Getting started' => '~New Player|Beginner|Getting Started|Starting|Character|Controls|FAQ|Tips|Dictionary|solo|Progression|XP Parties|Party~i',
    ];
    foreach ($rules as $g => $re) if (preg_match($re, $t)) return $g;
    return 'General';
}

// ----- HTML to lines -----
function clean(string $s): string
{
    $s = html_entity_decode($s, ENT_QUOTES | ENT_HTML5, 'UTF-8');
    $s = preg_replace('~\[\s*edit\s*\]~i', '', $s);
    $s = preg_replace('~\s+~u', ' ', $s);
    return trim($s);
}
function linksIn(DOMNode $n): array
{
    $out = [];
    if (!($n instanceof DOMElement)) return $out;
    foreach ($n->getElementsByTagName('a') as $a) {
        $href = $a->getAttribute('href');
        if (!preg_match('~^/(?!w/|File:|Category:|Special:|Template:)[^#?]+$~', $href)) continue;
        $txt = clean($a->textContent);
        if ($txt !== '' && mb_strlen($txt) <= 60) $out[$txt] = true;
    }
    return array_keys($out);
}
function walk(DOMNode $n, array &$lines): void
{
    foreach ($n->childNodes as $c) {
        if (!($c instanceof DOMElement)) continue;
        $tag = strtolower($c->tagName);
        $cls = ' ' . $c->getAttribute('class') . ' ';
        if (preg_match('~ (toc|mw-editsection|navbox|noprint|mw-empty-elt|reference|gallery) ~', $cls)) continue;
        if (in_array($tag, ['script', 'style', 'sup', 'img', 'figure'], true)) continue;
        if ($tag === 'h2') { $t = clean($c->textContent); if ($t !== '') $lines[] = ['h', $t]; continue; }
        if (in_array($tag, ['h3', 'h4', 'h5'], true)) { $t = clean($c->textContent); if ($t !== '') $lines[] = ['h3', $t]; continue; }
        if ($tag === 'p' || $tag === 'dd' || $tag === 'dt' || $tag === 'pre') {
            $t = clean($c->textContent);
            if ($t !== '') $lines[] = ['p', $t, linksIn($c)];
            continue;
        }
        if ($tag === 'li') {
            // Text of this item without its nested lists, then the nested lists as their own items.
            $copy = $c->cloneNode(true);
            foreach (iterator_to_array($copy->getElementsByTagName('ul')) as $u) $u->parentNode?->removeChild($u);
            foreach (iterator_to_array($copy->getElementsByTagName('ol')) as $u) $u->parentNode?->removeChild($u);
            $t = clean($copy->textContent);
            if ($t !== '') $lines[] = ['li', $t, linksIn($copy)];
            foreach ($c->childNodes as $cc) if ($cc instanceof DOMElement && in_array(strtolower($cc->tagName), ['ul', 'ol'], true)) walk($cc, $lines);
            continue;
        }
        if ($tag === 'tr') {
            $cells = [];
            foreach ($c->childNodes as $td) if ($td instanceof DOMElement) { $v = clean($td->textContent); if ($v !== '') $cells[] = $v; }
            if ($cells) $lines[] = ['li', implode(' | ', $cells), linksIn($c)];
            continue;
        }
        walk($c, $lines);
    }
}

$groups = [];
foreach ($titles as $title) {
    $r = api(['action' => 'parse', 'page' => $title, 'prop' => 'text', 'disableeditsection' => 1, 'redirects' => 1]);
    $html = $r['parse']['text']['*'] ?? '';
    if ($html === '') continue;
    $doc = new DOMDocument();
    libxml_use_internal_errors(true);
    $doc->loadHTML('<?xml encoding="utf-8"?><div>' . $html . '</div>');
    libxml_clear_errors();
    $lines = [];
    walk($doc->documentElement, $lines);
    if (count($lines) < 3) continue; // empty stubs
    $groups[groupOf($title)][] = ['title' => $title, 'lines' => $lines];
    usleep(250000); // be gentle with the wiki
}

// ----- write Lua -----
function lq(string $s): string
{
    $s = str_replace(['\\', '"', "\r", "\n"], ['\\\\', '\\"', '', '\\n'], $s);
    return '"' . preg_replace_callback('~[\x00-\x1F]~', fn($m) => sprintf('\\%03d', ord($m[0])), $s) . '"';
}
$order = ['Getting started', 'Events', 'Crafting', 'Fishing and clamming', 'Equipment', 'Jobs', 'Macros', 'General'];
echo "-- Guides from the HorizonXI wiki (horizonffxi.wiki, CC BY-SA 4.0), converted to plain text.\n";
echo '-- Built ' . gmdate('Y-m-d') . " by tools/update_guides.php.\n";
echo "return {\n";
foreach ($order as $g) {
    if (empty($groups[$g])) continue;
    echo '{ group = ' . lq($g) . ", pages = {\n";
    foreach ($groups[$g] as $p) {
        echo '{ title = ' . lq($p['title']) . ", lines = {\n";
        foreach ($p['lines'] as $l) {
            $links = '';
            if (!empty($l[2])) $links = ', { ' . implode(', ', array_map('lq', $l[2])) . ' }';
            echo '{ ' . lq($l[0]) . ', ' . lq($l[1]) . $links . " },\n";
        }
        echo "} },\n";
    }
    echo "} },\n";
}
echo "}\n";
