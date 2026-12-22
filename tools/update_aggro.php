<?php
// Builds aggro_mobs.lua (aggro warning tint) from the HorizonXI wiki (horizonffxi.wiki,
// CC BY-SA 4.0): each area page's "Regular Monsters Found Here" and "Notorious Monsters Found Here"
// tables (Category:Areas). Only aggressive monsters that detect by sight or sound are kept.
// Usage:  php tools/update_aggro.php aggro_mobs.lua
declare(strict_types=1);
require __DIR__ . '/wiki_lib.php';

$out = $argv[1] ?? 'aggro_mobs.lua';
$mobs = []; // name => [ [zone, min, max, flags], ... ]
$zones = 0;
foreach (wiki_category('Areas') as $zone) {
    $html = wiki_html($zone);
    if ($html === '' || stripos($html, 'Monsters Found Here') === false) continue;
    $zones++;
    $doc = new DOMDocument();
    @$doc->loadHTML('<?xml encoding="utf-8"?>' . $html);
    $xp = new DOMXPath($doc);
    foreach ($xp->query('//h2[.//*[contains(@id,"Monsters_Found_Here")]] | //h2[contains(@id,"Monsters_Found_Here")]') as $h2) {
        $hid = $h2->textContent;
        if (stripos($hid, 'Monsters') === false) continue;
        // Every table between this heading and the next one (some pages wrap them in divs).
        $tables = [];
        for ($n = $h2->nextSibling; $n !== null; $n = $n->nextSibling) {
            if (!($n instanceof DOMElement)) continue;
            if ($n->tagName === 'h2') break;
            if ($n->tagName === 'table') $tables[] = $n;
            else foreach ($xp->query('.//table', $n) as $t) $tables[] = $t;
        }
        foreach ($tables as $tbl) {
        $cols = [];
        foreach ($xp->query('./tr|./tbody/tr', $tbl) as $tr) {
            $ths = $xp->query('./th', $tr);
            if ($ths->length > 0) { $cols = []; foreach ($ths as $i => $th) $cols[strtolower(trim($th->textContent))] = $i; continue; }
            $tds = $xp->query('./td', $tr);
            if (!isset($cols['name'], $cols['notes']) || $tds->length <= $cols['notes']) continue;
            $nameTd = $tds->item($cols['name']);
            $a = $xp->query('./a', $nameTd)->item(0);
            $name = trim($a ? $a->textContent : strtok($nameTd->textContent, "\n"));
            $note = strtolower(trim($xp->query('.//small', $nameTd)->item(0)?->textContent ?? ''));
            if ($name === '' || str_contains($note, 'fished up')) continue; // only there when someone fishes it up
            $name = strtolower(preg_replace('~\s*\((?:nm|monster)\)$~i', '', $name));
            $flagsTxt = strtoupper($tds->item($cols['notes'])->textContent);
            $tags = array_map('trim', preg_split('~[,/]~', $flagsTxt));
            $f = '';
            if (in_array('A', $tags, true)) $f .= 'a';
            // True sight / true hearing also mean it detects by sight / sound.
            if (in_array('S', $tags, true) || in_array('T(S)', $tags, true)) $f .= 's';
            if (in_array('H', $tags, true) || in_array('T(H)', $tags, true)) $f .= 'h';
            if (in_array('T(S)', $tags, true)) $f .= 't';
            if (in_array('T(H)', $tags, true)) $f .= 'u';
            if (strpos($f, 'a') !== 0 || !preg_match('~[sh]~', $f)) continue;
            $lv = [0, 0];
            if (isset($cols['level']) && preg_match_all('~(\d+)(?:\s*-\s*(\d+))?~', $tds->item($cols['level'])->textContent, $m, PREG_SET_ORDER)) {
                $last = end($m);
                $lv = [(int)$last[1], (int)($last[2] ?? $last[1] ?: $last[1])];
                if ($lv[1] === 0) $lv[1] = $lv[0];
            }
            $mobs[$name][] = [$zone, $lv[0], $lv[1], $f];
        }
        }
    }
}
// Zones whose area page has no monster tables (Dynamis, Limbus, battlefields, (S) areas...): keep
// the rows the current file has for them (they came from the wiki bestiary's monster pages).
$read = [];
foreach ($mobs as $rows) foreach ($rows as $r) $read[$r[0]] = true;
if (is_file($out)) {
    preg_match_all('~^\["((?:[^"\\\\]|\\\\.)*)"\]=\{(.*)\},?$~m', file_get_contents($out), $mm, PREG_SET_ORDER);
    foreach ($mm as $m) {
        $name = stripcslashes($m[1]);
        preg_match_all('~\{"((?:[^"\\\\]|\\\\.)*)",(\d+),(\d+),"([a-z]*)"\}~', $m[2], $rr, PREG_SET_ORDER);
        foreach ($rr as $r) {
            $zone = stripcslashes($r[1]);
            if (!isset($read[$zone])) $mobs[$name][] = [$zone, (int)$r[2], (int)$r[3], $r[4]];
        }
    }
}
ksort($mobs, SORT_STRING);
$lua = "-- Aggressive monsters for the aggro warning tint, built from the HorizonXI wiki area pages\n"
    . "-- (horizonffxi.wiki, CC BY-SA 4.0: \"Regular / Notorious Monsters Found Here\"). Built by tools/update_aggro.php.\n"
    . "-- [lowercase monster name] = { { zone, min level, max level, flags }, ... }\n"
    . "-- flags: a = aggressive, s = sight, h = sound, t = true sight, u = true hearing.\n"
    . "-- Only aggressive sight/sound monsters are listed (fished-up ones left out).\nreturn {\n";
foreach ($mobs as $name => $rows) {
    $rs = array_map(fn($r) => '{' . lua_str($r[0]) . ',' . $r[1] . ',' . $r[2] . ',' . lua_str($r[3]) . '}', $rows);
    $lua .= '[' . lua_str($name) . ']={' . implode(',', array_values(array_unique($rs))) . "},\n";
}
$lua .= "}\n";
$old = is_file($out) ? preg_match_all('~^\["~m', file_get_contents($out)) : null;
fwrite(STDERR, "$zones areas read\n");
write_checked($out, $lua, count($mobs), 300, $old);
