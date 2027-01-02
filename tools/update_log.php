<?php
// Builds log_guides.lua (quest and mission walkthroughs for the Quests / Missions lists and key
// items) from the HorizonXI wiki (horizonffxi.wiki, CC BY-SA 4.0): every page in Category:Quests
// and Category:Missions: header fields, previous / next links, key items and the walkthrough text.
// Usage:  php tools/update_log.php log_guides.lua
declare(strict_types=1);
require __DIR__ . '/wiki_lib.php';
require __DIR__ . '/borghertz.php';

$out = $argv[1] ?? 'log_guides.lua';
const HEADERS = ['Quest Header', 'Mission Header', 'Quest', 'Mission', 'Borghertz Quest'];
const SKIP = ['quest name', 'mission name', 'expansion', 'image', 'name', 'items', 'type'];
const LABELS = ['startnpc' => 'Start', 'reward' => 'Rewards', 'start location add' => 'Also at', 'items needed' => 'Items needed', 'haap' => 'HAAP'];
// Header rows in this order (others after them, in the page's order).
const ORDER = ['Type', 'Description', 'Client', 'Start', 'Start location', 'Also at', 'Fame', 'Fame level', 'Level', 'Requirements',
    'Items needed', 'Rewards', 'Title', 'Repeatable', 'HAAP', 'Previous', 'Next'];

function squash(string $s): string { return preg_replace('~[^a-z0-9]~', '', strtolower($s)); }

// Unwraps {{Collapsible | ...}} / {{spoiler2|...}} style boxes (keeps their text).
function unwrap(string $t): string
{
    foreach (['Collapsible', 'spoiler2', 'Spoiler', 'spoiler'] as $n) {
        for ($k = 0; $k < 20; $k++) {
            $b = wiki_template($t, $n);
            if ($b === null) break;
            $inner = (strpos($b, '|') === false) ? '' : preg_replace('~^[^|]*\|~s', '', $b, 1);
            $t = str_replace('{{' . $b . '}}', "\n" . $inner . "\n", $t);
        }
    }
    return $t;
}

// Removes every {{...}} that spans more than one line.
function dropBlocks(string $t): string
{
    $out = '';
    $len = strlen($t);
    for ($i = 0; $i < $len; $i++) {
        if ($t[$i] === '{' && ($t[$i + 1] ?? '') === '{') {
            $depth = 0;
            for ($j = $i; $j < $len - 1; $j++) {
                if ($t[$j] === '{' && $t[$j + 1] === '{') { $depth++; $j++; continue; }
                if ($t[$j] === '}' && $t[$j + 1] === '}') { $depth--; $j++; if ($depth === 0) break; }
            }
            $span = substr($t, $i, $j - $i + 1);
            if (strpos($span, "\n") !== false) { $i = $j; continue; }
            $out .= $span; $i = $j; continue;
        }
        $out .= $t[$i];
    }
    return $out;
}

// Puts in the text of pages shown inside other pages: {{:Page}} (all of it) and {{#section:Page|name}}
// (one part). Missions 4-1 and 5-1 keep their shared steps on such a page.
function expandPages(array $texts): array
{
    $whole = '~\{\{\s*:\s*([^{}|]+?)\s*(?:\|[^{}]*)?\}\}~';
    $part = '~\{\{\s*#(?:section|lst)\s*:\s*([^{}|]+?)\s*\|\s*([^{}|]+?)\s*\}\}~i';
    $have = [];
    for ($pass = 0; $pass < 3; $pass++) {
        $want = [];
        foreach ($texts as $t) foreach ([$whole, $part] as $re) if (preg_match_all($re, $t, $m)) foreach ($m[1] as $n) $want[$n] = true;
        if (!$want) break;
        $have += wiki_texts(array_map('strval', array_keys(array_diff_key($want, $have))));
        foreach ($texts as $k => $t) {
            $t = preg_replace_callback($whole, function ($m) use ($have) {
                $x = preg_replace('~<noinclude>.*?</noinclude>~s', '', $have[$m[1]] ?? '');
                if (preg_match_all('~<onlyinclude>(.*?)</onlyinclude>~s', $x, $o)) $x = implode('', $o[1]);
                return preg_replace('~</?includeonly>~', '', $x);
            }, $t);
            $texts[$k] = preg_replace_callback($part, function ($m) use ($have) {
                if (!isset($have[$m[1]])) return $m[0]; // fetched in the next pass
                $n = '\s*=\s*"?' . preg_quote($m[2], '~') . '"?\s*/>';
                return preg_match_all('~<section\s+begin' . $n . '(.*?)<section\s+end' . $n . '~s', $have[$m[1]] ?? '', $o) ? trim(implode("\n", $o[1])) : '';
            }, $t);
        }
    }
    return $texts;
}

// One line of wiki markup -> plain text (locations as "Zone (H-8)", key items as "KI: ").
function conv(string $s): string
{
    $s = str_replace('{{!}}', '|', $s);
    // {{Location|area|H-8|map=Map 2}} and {{Location Tooltip|area=..|pos=..|map=..}} -> "area (Map 2, H-8)".
    $s = preg_replace_callback('~\{\{\s*Location(?:\s+Tooltip)?\s*\|([^{}]*)\}\}~i', function ($m) {
        $f = wiki_fields('x|' . $m[1]);
        $pos = trim($f['pos'] ?? ($f['2'] ?? ''), ' ()');
        if ($pos === '' && ($f['text'] ?? '') !== '') return $f['text'];
        $in = array_filter([$f['map'] ?? '', $pos]);
        return str_replace('_', ' ', $f['area'] ?? ($f['1'] ?? '')) . ($in ? ' (' . implode(', ', $in) . ')' : '');
    }, $s);
    // {{Position|area|H-8|Map 2|pos 2=H-9}} -> "(area, Map 2, H-8 / H-9)".
    $s = preg_replace_callback('~\{\{\s*Position\s*\|([^{}]*)\}\}~i', function ($m) {
        $f = wiki_fields('x|' . $m[1]);
        $at = array_filter([$f['2'] ?? '', $f['pos 2'] ?? '', $f['pos 3'] ?? '', $f['pos 4'] ?? '']);
        return '(' . implode(', ', array_filter([$f['1'] ?? '', $f['map'] ?? ($f['3'] ?? ''), implode(' / ', $at)])) . ')';
    }, $s);
    $s = preg_replace('~\{\{\s*[Kk]ey[Ii]tem\s*\}\}~', 'KI: ', $s);
    $s = preg_replace('~\{\{\s*color\s*\|(?:\s*style\s*=[^|{}]*\|)?[^|{}]*\|([^{}]*)\}\}~i', '$1', $s);
    $s = preg_replace('~\{\{\s*changes\s*\|\s*(?:HorizonXI\s+)?([^{}|=]+)[^{}]*\}\}~i', ' (HorizonXI: $1)', $s);
    $s = preg_replace('~\{\{\s*Item Tooltip\s*\|([^|}]*)[^}]*\}\}~', '$1', $s);
    $s = preg_replace('~<br\s*/?>~i', ', ', $s);
    return trim(preg_replace('~\s*,\s*(,\s*)+~', ', ', wiki_plain($s)), " ,");
}

// Links in a Previous / Next value: page names ("Bastok Mission 2-2{{!}}Wading Beasts" -> the page).
function linksOf(string $v): array
{
    $v = str_replace('{{!}}', '|', $v);
    $out = [];
    if (preg_match_all('~\[\[([^|\]]+)~', $v, $m)) foreach ($m[1] as $l) $out[] = trim($l);
    elseif (trim($v) !== '') foreach (preg_split('~<br\s*/?>|\n~i', $v) as $p) {
        $p = trim(explode('|', $p)[0]);
        if ($p !== '') $out[] = wiki_plain($p);
    }
    return array_values(array_unique($out));
}

$qTitles = wiki_category('Quests');
$mTitles = wiki_category('Missions');
$isM = array_flip($mTitles);
$pages = [];
$keysQ = [];
$keysM = [];
foreach (expandPages(wiki_texts(array_unique(array_merge($qTitles, $mTitles)))) as $title => $text) {
    if (preg_match('~^\s*#redirect~i', $text) || preg_match('~\{\{\s*delete~i', $text)) continue;
    $text = preg_replace('~<!--.*?-->~s', '', $text);
    $text = preg_replace('~<(s|strike|del)>.*?</\1>~s', '', $text); // struck out: no longer true
    $text = borghertz_page($text); // the 15 artifact hands quests: their steps are in a template
    $text = preg_replace('~<(div|span)\s+class="toaulive">.*?</\1>~s', '', $text); // "Coming soon" notes the wiki hides since Aht Urhgan opened
    $p = ['h' => [], 'pv' => [], 'nx' => [], 'k' => [], 'n' => ''];
    $hdrBody = null;
    foreach (HEADERS as $hn) { $hdrBody = wiki_template($text, $hn); if ($hdrBody !== null) break; }
    $desc = wiki_template($text, 'Quest/Description');
    $fields = $hdrBody !== null ? wiki_fields($hdrBody) : [];
    $df = $desc !== null ? wiki_fields($desc) : [];
    $p['n'] = preg_replace('~^[A-Z]{1,4}\d+[a-z]?:?\s+(?=\S)~', '', conv($fields['mission name'] ?? '')); // "ZM16 The ..." -> "The ..."

    $h = [];
    if (($fields['type'] ?? '') !== '') $h[] = ['Type', conv($fields['type'])];
    $d = conv($fields['description'] ?? ($df['summary'] ?? ''));
    if ($d !== '') $h[] = ['Description', $d];
    if (($df['client'] ?? '') !== '') $h[] = ['Client', conv($df['client'])];
    $rewardKI = [];
    foreach ($fields as $k => $v) {
        if ($k === 'previous quest') $k = 'previous';
        if (in_array($k, SKIP, true) || $k === 'description' || is_numeric($k)) continue;
        $val = conv($v);
        if ($val === '') continue;
        $label = LABELS[$k] ?? ucfirst($k);
        if ($k === 'previous' || $k === 'next') $val = trim(preg_replace('~^.*\|~', '', $val)); // "Page|Name" -> Name
        if ($k === 'previous' || $k === 'next') $p[$k === 'previous' ? 'pv' : 'nx'] = linksOf($v);
        if ($k === 'reward' || $k === 'rewards') {
            if (preg_match_all('~\{\{\s*[Kk]ey[Ii]tem\s*\}\}\s*\[\[([^|\]]+)~', $v, $m)) $rewardKI = array_map('trim', $m[1]);
        }
        $h[] = [$label, $val];
    }
    $pos = array_flip(ORDER);
    $idx = array_keys($h);
    usort($idx, fn($a, $b) => [$pos[$h[$a][0]] ?? 99, $a] <=> [$pos[$h[$b][0]] ?? 99, $b]);
    $p['h'] = array_map(fn($i) => $h[$i], $idx);
    // Key items named on the page: rewards first, then in page order.
    $kis = [];
    foreach ($rewardKI as $ki) $kis[$ki] = true;
    if (preg_match_all('~\{\{\s*[Kk]ey[Ii]tem\s*\}\}\s*\[\[([^|\]]+)~', $text, $m)) foreach ($m[1] as $ki) if (!isset($kis[trim($ki)])) $kis[trim($ki)] = false;
    foreach ($kis as $ki => $rw) $p['k'][] = [$ki, $rw];
    // Walkthrough text.
    $body = $text;
    foreach ([$hdrBody, $desc] as $tb) if ($tb !== null) $body = str_replace('{{' . $tb . '}}', '', $body);
    $body = unwrap($body);
    $body = preg_replace('~\[\[\s*Category:[^\]]*\]\]~i', '', $body);
    $body = preg_replace('~</?(div|span|center|small|big)[^>]*>~i', "\n", $body);
    $body = preg_replace('~\[\[\s*(File|Image):(?:[^\[\]]|\[\[[^\[\]]*\]\])*\]\]~i', '', $body); // captions can hold links
    $body = preg_replace('~^\{\|[^\n]*\bcopmissions\b.*?^\|\}~ms', '', $body); // the links between the paths of Promathia 5-3
    $body = dropBlocks($body); // other infoboxes (NPC, key item...)
    $lines = [];
    foreach (preg_split('~\n~', $body) as $ln) {
        $ln = rtrim($ln);
        if (preg_match('~^(=+)\s*(.*?)\s*=+\s*$~', $ln, $m)) { $t = conv($m[2]); if ($t !== '') $lines[] = '#' . $t; continue; }
        // Tables: row breaks dropped, each row of cells as "- a | b".
        if (preg_match('~^\s*(\{\||\|\}|\|-)~', $ln)) continue;
        if (preg_match('~^\s*([!|])(.*)$~', $ln, $m)) {
            $cells = [];
            foreach (preg_split($m[1] === '!' ? '~!!|\|\|~' : '~\|\|~', $m[2]) as $c) {
                $c = preg_replace('~^[^|\[{]*=[^|\[{]*\|(?!\|)~', '', $c); // cell attributes
                $cells[] = conv($c);
            }
            $t = trim(implode(' | ', $cells), ' |');
            if ($t !== '') $lines[] = '- ' . $t;
            continue;
        }
        if (preg_match('~^-{4,}$~', $ln)) continue; // rule
        if (preg_match('~^(:*\s*[*#](?:\s*[*#:])*)\s*(.*)$~', $ln, $m)) { // "*", "**", ":*" ...
            $t = conv($m[2]);
            $depth = strlen(preg_replace('~\s~', '', $m[1]));
            if ($t !== '') $lines[] = str_repeat('  ', $depth - 1) . '- ' . $t;
            continue;
        }
        if (preg_match('~^:+\s*(.*)$~', $ln, $m)) { $t = conv($m[1]); if ($t !== '') $lines[] = '- ' . $t; continue; }
        $t = conv($ln);
        if ($t !== '' && !preg_match('~^__\w+__$~', $t)) $lines[] = $t;
    }
    // Drop headings with nothing under them at the end.
    while ($lines && $lines[count($lines) - 1][0] === '#') array_pop($lines);
    $p['b'] = implode("\n", $lines);
    $pages[$title] = $p;
    // Names a log entry may use: the title, the mission name (each part of "A / B"), and each
    // without "(...)", a leading "The / A / An", "Promotion:" or a "ZM16:" style code.
    $names = [$title];
    foreach (preg_split('~\s+/\s+~', $p['n']) as $part) if ($part !== '') $names[] = $part;
    $vars = [];
    foreach ($names as $nm) {
        $nm = preg_replace('~^[A-Z]{1,4}\d+[a-z]?:\s*~', '', $nm);
        $vars[] = $nm;
        $b0 = preg_replace('~\s*\([^)]*\)$~', '', $nm);
        $vars[] = $b0;
        $vars[] = preg_replace('~^(the|an?|promotion:)\s+~i', '', $b0);
    }
    $target = isset($isM[$title]) ? 'keysM' : 'keysQ';
    foreach ($vars as $i => $v) {
        $k = squash($v);
        if ($k === '') continue;
        if ($i === 0 || !isset(${$target}[$k])) ${$target}[$k] = $title;
    }
}
// Names the game's log uses that no page title or mission name gives.
const ALIASES = ['m' => ['journeytobastok' => "San d'Oria Mission 2-3", 'journeytowindurst' => "San d'Oria Mission 2-3"],
    'q' => ['twentyinpirateyears' => '20 in Pirate Years']];
foreach (ALIASES['m'] as $k => $t) if (isset($pages[$t]) && !isset($keysM[$k])) $keysM[$k] = $t;
foreach (ALIASES['q'] as $k => $t) if (isset($pages[$t]) && !isset($keysQ[$k])) $keysQ[$k] = $t;
ksort($pages, SORT_STRING);
ksort($keysQ, SORT_STRING);
ksort($keysM, SORT_STRING);
$lua = "-- Quest and mission walkthroughs for InfoManager, taken from the HorizonXI wiki\n"
    . "-- (https://horizonffxi.wiki), Category:Quests and Category:Missions. Wiki text is CC BY-SA 4.0 (https://creativecommons.org/licenses/by-sa/4.0/).\n"
    . "-- Built by tools/update_log.php: pages[title] = { n = mission name, pv / nx = previous / next page names, h = { {field, value}, ... }, b = walkthrough text },\n"
    . "-- keys.q / keys.m map a squashed name (lowercase letters and digits) to a page title.\n"
    . "-- In b, lines starting with # are section headings. k lists key items the page names\n"
    . "-- ({name} or {name, true} when the key item is a reward).\nreturn {\npages = {\n";
foreach ($pages as $t => $p) {
    $parts = [];
    if ($p['n'] !== '') $parts[] = 'n=' . lua_str($p['n']);
    if ($p['pv']) $parts[] = 'pv={' . implode(',', array_map('lua_str', $p['pv'])) . '}';
    if ($p['nx']) $parts[] = 'nx={' . implode(',', array_map('lua_str', $p['nx'])) . '}';
    $parts[] = 'h={' . implode(',', array_map(fn($f) => '{' . lua_str($f[0]) . ',' . lua_str($f[1]) . '}', $p['h'])) . '}';
    if ($p['k']) $parts[] = 'k={' . implode(',', array_map(fn($k) => '{' . lua_str($k[0]) . ($k[1] ? ',true' : '') . '}', $p['k'])) . '}';
    $parts[] = 'b=' . lua_str($p['b']);
    $lua .= '[' . lua_str($t) . ']={' . implode(',', $parts) . "},\n";
}
$lua .= "},\nkeys = {\nq = {\n";
foreach ($keysQ as $k => $t) $lua .= '[' . lua_str($k) . ']=' . lua_str($t) . ",\n";
$lua .= "},\nm = {\n";
foreach ($keysM as $k => $t) $lua .= '[' . lua_str($k) . ']=' . lua_str($t) . ",\n";
$lua .= "},\n},\n}\n";
$old = null;
if (is_file($out)) {
    $o = file_get_contents($out);
    $a = strpos($o, 'pages = {');
    $b = strpos($o, "\nkeys = {");
    if ($a !== false && $b !== false) $old = preg_match_all('~^\["~m', substr($o, $a, $b - $a));
}
write_checked($out, $lua, count($pages), 500, $old);
