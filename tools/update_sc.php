<?php
// Builds sc_data.lua (Skillchains tab): every weapon skill page's Infobox Weapon Skill on the
// HorizonXI wiki (horizonffxi.wiki, CC BY-SA 4.0): name, weapon type, skillchain properties,
// skill level, main jobs and unlock quest. Also the avatars' Blood Pacts, from the list on the wiki's
// Skillchains page. (Not from the Blood Pact page: that one still gives the level 70 pacts their retail
// properties, which HorizonXI removed.)
// Usage:  php tools/update_sc.php sc_data.lua
declare(strict_types=1);
require __DIR__ . '/wiki_lib.php';

const ERA_JOBS = ['Warrior', 'Monk', 'White Mage', 'Black Mage', 'Red Mage', 'Thief', 'Paladin', 'Dark Knight', 'Beastmaster',
    'Bard', 'Ranger', 'Samurai', 'Ninja', 'Dragoon', 'Summoner'];
$out = $argv[1] ?? 'sc_data.lua';
$titles = wiki_category('Weapon Skills');
$rows = [];
foreach (wiki_texts($titles) as $title => $text) {
    $body = wiki_template($text, 'Infobox Weapon Skill');
    if ($body === null) continue;
    $f = wiki_fields($body);
    $type = wiki_plain($f['type'] ?? '');
    $props = [];
    foreach (['skillchain property', 'skillchain property 2', 'skillchain property 3'] as $k) {
        $v = wiki_plain($f[$k] ?? '');
        if ($v !== '') $props[] = $v;
    }
    if ($type === '' || !$props) continue;
    $jobs = [];
    $mj = wiki_plain($f['main jobs'] ?? '');
    // HorizonXI has the 15 original jobs only (no Treasures of Aht Urhgan jobs or later).
    foreach (preg_split('~\s*(?:,|/|\band\b|\n|\*)\s*~', $mj) as $j) if (in_array(trim($j), ERA_JOBS, true)) $jobs[] = trim($j);
    $rows[] = ['n' => $title, 't' => $type, 'p' => $props, 'l' => wiki_plain($f['skill level'] ?? ''),
        'j' => $jobs, 'q' => wiki_plain($f['quest'] ?? '')];
}
// The list is one table row: the names in the first cell ("1: [[Ifrit]]: [[Punch]]"), then a cell for
// each of the A, B and C properties with one line per pact ("-" for none).
$page = wiki_texts(['Category:Skillchains'])['Category:Skillchains'] ?? '';
$at = strpos($page, 'id="bloodpacts"');
$end = ($at === false) ? false : strpos($page, "\n|}", $at);
$cells = ($end === false) ? [''] : preg_split('~^\| align="center" \|~m', substr($page, $at, $end - $at));
$n = preg_match_all('~^(\d+): \[\[([^\]|]+)\]\]: \[\[(?:[^\]|]*\|)?([^\]]+)\]\]~m', $cells[0], $pacts, PREG_SET_ORDER);
$cols = [];
foreach (array_slice($cells, 1, 3) as $c) {
    preg_match_all('~\{\{Property\|\s*(\w+)\s*\}\}|^-[ \t]*$~m', $c, $m);
    $cols[] = $m[1];
}
if ($n < 10 || count($cols[0] ?? []) !== $n) {
    fwrite(STDERR, "$out: the Blood Pact list was not understood ($n pacts), not written\n");
    exit(2);
}
foreach ($pacts as $i => $m) {
    $props = [];
    foreach ($cols as $c) if (($c[$i] ?? '') !== '') $props[] = $c[$i];
    if ($props) $rows[] = ['n' => trim($m[3]), 't' => 'Blood Pact', 'p' => $props, 'l' => $m[1], 'j' => ['Summoner'], 'q' => '', 'a' => trim($m[2])];
}
usort($rows, fn($a, $b) => [$a['t'], $a['n']] <=> [$b['t'], $b['n']]);
$lua = "-- Weapon skills, avatars' Blood Pacts and their skillchain properties, from the HorizonXI wiki (horizonffxi.wiki, CC BY-SA 4.0).\n"
    . "-- Built by tools/update_sc.php.\nreturn {\n";
foreach ($rows as $r) {
    $lua .= '{ n = ' . lua_str($r['n']) . ', t = ' . lua_str($r['t']) . ', p = { ' . implode(', ', array_map('lua_str', $r['p']))
        . ' }, l = ' . lua_str($r['l']) . ', j = { ' . implode(', ', array_map('lua_str', $r['j'])) . ' }'
        . ($r['q'] !== '' ? ', q = ' . lua_str($r['q']) : '')
        . (isset($r['a']) ? ', a = ' . lua_str($r['a']) : '') . " },\n";
}
$lua .= "}\n";
$old = is_file($out) ? substr_count(file_get_contents($out), "\n{ n = ") : null;
write_checked($out, $lua, count($rows), 100, $old);
