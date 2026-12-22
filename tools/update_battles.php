<?php
// Builds battles_data.lua (Battles tab): every BCNM / KSNM page in Category:Battlefields on the
// HorizonXI wiki (horizonffxi.wiki, CC BY-SA 4.0): header fields, monsters and reward groups.
// Usage:  php tools/update_battles.php battles_data.lua
declare(strict_types=1);
require __DIR__ . '/wiki_lib.php';

$out = $argv[1] ?? 'battles_data.lua';
function rate(string $cell): string
{
    if (preg_match('~asb\s*=\s*(\d+)\s*/\s*(\d+)~', $cell, $m) && (int)$m[2] > 0) {
        $p = round((int)$m[1] * 100 / (int)$m[2], 1);
        return rtrim(rtrim(number_format($p, 1, '.', ''), '0'), '.') . '%';
    }
    if (preg_match('~(\d+(?:\.\d+)?)\s*%~', wiki_plain($cell), $m)) return $m[1] . '%';
    return '';
}
$rows = [];
foreach (wiki_texts(wiki_category('Battlefields')) as $title => $text) {
    $body = wiki_template($text, 'Battlefield Header');
    if ($body === null || preg_match('~\{\{\s*delete~i', $text)) continue;
    $f = wiki_fields($body);
    $type = strtoupper(wiki_plain($f['type'] ?? ''));
    if ($type !== 'BCNM' && $type !== 'KSNM') continue;
    $r = ['n' => wiki_plain($f['name'] ?? '') ?: $title, 'type' => $type, 'zone' => wiki_plain($f['zone'] ?? ''),
        'lvl' => wiki_plain($f['level'] ?? ''), 'mem' => wiki_plain($f['members'] ?? ''), 'time' => wiki_plain($f['time'] ?? ''),
        'orb' => wiki_plain($f['entry item'] ?? ''), 'mobs' => [], 'loot' => []];
    // Monsters: first cell of each row of the table under ==Mobs==.
    if (preg_match('~==\s*Mobs\s*==(.*?)(?:\n==[^=]|$)~s', $text, $m) && preg_match('~\{\|(.*?)\n\|\}~s', $m[1], $t)) {
        foreach (preg_split('~\n\|-~', $t[1]) as $i => $rowTxt) {
            if (!preg_match('~^\s*\|(?!\})(.*)$~m', $rowTxt, $c)) continue;
            $cell = explode('||', $c[1])[0];
            $name = preg_replace('~\s+x\s+(\d)~', ' x$1', wiki_plain($cell));
            if ($name !== '' && stripos($rowTxt, '!') !== 1) $r['mobs'][] = $name;
        }
    }
    // Rewards: each small table under ==Possible Rewards== is a group: "! One of" then item rows.
    if (preg_match('~==\s*Possible Rewards\s*==(.*?)(?:\n==[^=]|$)~s', $text, $m)) {
        preg_match_all('~\{\|[^\n]*\n(.*?)\n\|\}~s', $m[1], $tables);
        foreach ($tables[1] as $tb) {
            if (!preg_match('~^!\s*(.+)$~m', $tb, $h)) continue;
            $k = preg_replace('~^[^|]*=[^|]*\|\s*~', '', $h[1]); // "width=.. | One of"
            $g = ['k' => wiki_plain($k), 'i' => []];
            if (stripos($g['k'], 'unknown') === 0) continue; // groupings nobody has worked out yet
            foreach (preg_split('~\n\|-~', $tb) as $rowTxt) {
                if (!preg_match('~^\|(?!-|\})(.*)$~m', $rowTxt, $c)) continue;
                if (!preg_match('~\[\[(?:[^|\]]*\|)?([^\]]+)\]\]~', $c[1], $nm)) continue;
                $rt = rate($c[1]);
                if ($rt === '' && stripos($g['k'], 'all of') === 0) $rt = '100%';
                $g['i'][] = [trim($nm[1]), $rt];
            }
            if ($g['i']) $r['loot'][] = $g;
        }
    }
    $rows[] = $r;
}
usort($rows, fn($a, $b) => [$a['type'], $a['n']] <=> [$b['type'], $b['n']]);
$lua = "-- BCNM / KSNM battle data generated from the HorizonXI wiki (horizonffxi.wiki), CC BY-SA 4.0.\n"
    . "-- Built by tools/update_battles.php.\nreturn {\n";
foreach ($rows as $r) {
    $loot = [];
    foreach ($r['loot'] as $g) {
        $items = array_map(fn($i) => '{' . lua_str($i[0]) . ',' . lua_str($i[1]) . '}', $g['i']);
        $loot[] = '{k=' . lua_str($g['k']) . ',i={' . implode(',', $items) . '}}';
    }
    $lua .= '{n=' . lua_str($r['n']) . ',type=' . lua_str($r['type']) . ',zone=' . lua_str($r['zone']) . ',lvl=' . lua_str($r['lvl'])
        . ',mem=' . lua_str($r['mem']) . ',time=' . lua_str($r['time']) . ',orb=' . lua_str($r['orb'])
        . ',mobs={' . implode(',', array_map('lua_str', $r['mobs'])) . '},loot={' . implode(',', $loot) . "}},\n";
}
$lua .= "}\n";
$old = is_file($out) ? substr_count(file_get_contents($out), "\n{n=") : null;
write_checked($out, $lua, count($rows), 40, $old);
