<?php
// Builds sc_data.lua (Skillchains tab): every weapon skill page's Infobox Weapon Skill on the
// HorizonXI wiki (horizonffxi.wiki, CC BY-SA 4.0): name, weapon type, skillchain properties,
// skill level, main jobs and unlock quest.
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
usort($rows, fn($a, $b) => [$a['t'], $a['n']] <=> [$b['t'], $b['n']]);
$lua = "-- Weapon skills and their skillchain properties, from the HorizonXI wiki (horizonffxi.wiki, CC BY-SA 4.0).\n"
    . "-- Built by tools/update_sc.php.\nreturn {\n";
foreach ($rows as $r) {
    $lua .= '{ n = ' . lua_str($r['n']) . ', t = ' . lua_str($r['t']) . ', p = { ' . implode(', ', array_map('lua_str', $r['p']))
        . ' }, l = ' . lua_str($r['l']) . ', j = { ' . implode(', ', array_map('lua_str', $r['j'])) . ' }'
        . ($r['q'] !== '' ? ', q = ' . lua_str($r['q']) : '') . " },\n";
}
$lua .= "}\n";
$old = is_file($out) ? substr_count(file_get_contents($out), "\n{ n = ") : null;
write_checked($out, $lua, count($rows), 100, $old);
