<?php
// The 15 "Borghertz's ... Hands" quests (artifact hands). Their wiki pages hold only {{Borghertz Quest|...}}: the
// steps are in that template. borghertz_page() fills the template in for a job and adds what the wiki keeps on
// other pages: who drops each coffer key (read from the key's page), where the coffers can be, how to get into
// the area, and notes on coffers and Dark Spark. Used by update_log.php.
declare(strict_types=1);

// Area => key's page is taken from the quest; 'in' = how to get there (wiki area, door and quest pages),
// 'at' = coffer spots, read off the wiki's treasure map pictures (so not rebuilt with the rest).
const BORGHERTZ_AREAS = [
    "Crawlers' Nest" => ['in' => ['Entrances: Rolanberry Fields (F-13) and (D-11).'],
        'at' => ['Map 2' => 'F-6, G-7, G-8', 'Map 3' => 'F-9, G-9']],
    'Garlaige Citadel' => ['in' => ['Entrance: Sauromugue Champaign (G-11).',
            'The coffers are past the First Banishing Gate (Map 1, I-9). Each Banishing Gate needs four people standing on its four switches, and stays open about 15 seconds.',
            'The Second Banishing Gate (Map 2, H-9) leads to Map 3. The Third Banishing Gate (Map 2, H-6) leads to the north end of Map 2.'],
        'at' => ['Map 2' => 'I-5, G-6, I-7', 'Map 3' => 'G-7, I-7, E-8, H-8']],
    'Beadeaux' => ['in' => ['Entrance: Pashhow Marshlands (L-11).', 'The coffers are in the tunnels (Map 2). The Quadav that drop the key are mostly in the underground part you enter from Map 1 (K-6).'],
        'at' => ['Map 2' => 'L-6, M-6, K-7, M-7, N-7, K-8']],
    'Monastic Cavern' => ['in' => ['The cavern is inside Davoi. Davoi is entered from Jugner Forest (G-12).', 'Take the cavern entrance at Davoi (H-11): it comes out at (H-10), south of the coffers.',
            'To find the Orcs of this level that are outside in Davoi, leave the cavern again at (I-8).'],
        'at' => ['' => 'H-7, I-7, G-8, H-8, H-9']],
    'Castle Zvahl Baileys' => ['in' => ['Entrance: Xarcabard (D-8).'], 'at' => ['Map 3' => 'F-6, J-6, H-8 (the middle), F-10, J-10']],
    'Castle Oztroja' => ['in' => ['Entrance: Meriphataud Mountains (L-8).',
            'The Brass Door on Map 1 (I-8) has two levers: one opens the door, the other opens a trap door under you.',
            'The Brass Door on Map 3 (G-8) has four levers and needs the right combination, which is shown at Map 3 (J-10).'],
        'at' => ['Map 3' => 'F-8, F-9 (behind the four-lever door)', 'Map 4' => 'G-8, H-9, I-10', 'Map 5' => 'G-7, H-7, H-8, H-9']],
    'The Eldieme Necropolis' => ['in' => ['Main entrance: Batallia Downs (I-10).', 'The gates on Map 1 are worked by levers, which takes two or more people.'],
        'at' => ['Map 1' => 'G-6, G-7, E-8, F-8', 'Map 2' => 'E-6, L-9, M-10, M-11, L-12']],
    "Ifrit's Cauldron" => ['in' => ['Entrances: Yhoator Jungle (G-6) and (I-5).', 'Flame Spouts block some tunnels: trade an Ice Cluster to one, or wait about 5 minutes for it to go down by itself (for about 30 seconds).'],
        'at' => ['Map 1' => 'G-7, H-7, F-9', 'Map 2' => 'G-8, I-8, H-9', 'Map 4' => 'F-7', 'Map 7' => 'G-8, I-8, G-9, H-11, J-11']],
    'Quicksand Caves' => ['in' => ['Maps 1 and 2 are entered from Eastern Altepa Desert.',
            'Doors with a weight pad need a total weight of 3 on the pad: Galka 3, Hume, Elvaan and Mithra 2, Tarutaru 1.'],
        'at' => ['Map 1' => 'E-10, J-11, J-13', 'Map 2' => 'H-8, C-9, M-9, F-10, K-10, E-11, H-11']],
    'Temple of Uggalepih' => ['in' => ['Entrances: Yhoator Jungle (J-11, the main one), (H-11) and (J-9).'],
        'at' => ['Map 2' => 'E-7, G-7, I-7, E-8, G-8, H-8, G-9, G-10, I-10, J-11']],
    'Kuftal Tunnel' => ['in' => ['Entrances: Western Altepa Desert (H-4) to Map 1, and Cape Teriggan to Map 2.'],
        'at' => ['Map 1' => 'H-6, H-7', 'Map 2' => 'I-4, F-6, J-7, J-8, D-9, H-9, G-10, K-11']],
    'Sea Serpent Grotto' => ['in' => ['Entrance: Yuhtunga Jungle (E-11).',
            'The coffers and most monsters that drop the key are behind the Mythril Door. Bring a Mythril Beastcoin: examine the ??? on the wall at (H-11) until you see a message about mythril, then give it the coin (from Allakhazam).'],
        'at' => ['Map 3' => 'F-6, G-6, H-7, H-8, D-9, F-9, I-9, C-10, G-10, E-11']],
    'Toraimarai Canal' => ['in' => ['Entrances: Windurst Walls (H-3) if you have the Rhinostery Certificate (from the quest Toraimarai Turmoil), or through Inner Horutoto Ruins.'],
        'at' => ['Map 1' => 'I-9', 'Map 2' => 'G-8, I-8, J-8, D-9, H-9, E-10, F-10, G-10, J-10, H-11']],
    'The Boyahda Tree' => ['in' => ["Entrances: The Sanctuary of Zi'Tah (J-12) and (K-12)."],
        'at' => ['Map 1' => 'D-4, A-5, B-5, D-5, E-6, H-6, F-7, G-7, I-7, J-7, J-8, H-9, J-9, H-12']],
];
// The area a coffer key opens: one page gives the key's name where the area goes.
const BORGHERTZ_FIX = ['Zvahl Coffer Key' => 'Castle Zvahl Baileys', 'Boyahda Tree' => 'The Boyahda Tree'];

// A key page's "Dropped By" table -> "10% drop: Name (level 60-63: Map 2 F-7), ..." lines.
function borghertz_drops(string $text, string $area): array
{
    if (!preg_match('~===\s*Dropped (?:By|From)\s*===(.*?)\n\|\}~s', $text, $m)) return [];
    $cols = [];
    $name = '';
    $keep = 0;
    $out = [];
    foreach (preg_split('~\n\|-[^\n]*~', $m[1]) as $row) {
        $cells = [];
        foreach (explode("\n", $row) as $ln) {
            if (preg_match('~^!\s*(.+)$~', $ln, $h)) { $cols[] = strtolower(trim($h[1])); continue; }
            if (!preg_match('~^\|(?!\+)(.*)$~', $ln, $c)) continue;
            $c = $c[1];
            $span = preg_match('~rowspan\s*=\s*"?(\d+)~', $c, $s) ? (int)$s[1] : 1;
            $cells[] = [trim(preg_replace('~^[^|\[{]*=[^|\[{]*\|~', '', $c)), $span];
        }
        if (!$cells) continue;
        if ($keep > 0) { $keep--; array_unshift($cells, [$name, 1]); }
        elseif ($cells[0][1] > 1) $keep = $cells[0][1] - 1;
        $name = $cells[0][0];
        $r = [];
        foreach ($cells as $i => $c) foreach (['name', 'drop', 'level', 'zone'] as $k) if (strpos($cols[$i] ?? '', $k) === 0) $r[$k] = $c[0];
        $rate = preg_match('~(\d+)\s*%~', $r['drop'] ?? '', $x) ? $x[1] . '%' : 'Other';
        $who = trim(wiki_plain($r['name'] ?? ''));
        if ($who === '') continue;
        $lvl = trim(wiki_plain($r['level'] ?? ''));
        // Where: the squares if the page has them, and the zone if it isn't the coffer's.
        $at = [];
        foreach (preg_split('~<br\s*/?>~', $r['zone'] ?? '') as $z) {
            $t = trim(conv($z));
            if (strpos($z, 'pos 2') !== false) { // {{Location|area|map=Map 2|F-7|pos 2=F-8}}: conv gives the first only
                preg_match_all('~\b[A-O]-\d+~', $z, $p);
                preg_match('~map=(Map \d+)~', $z, $mp);
                $at[] = ($mp[1] ?? '') . ' ' . implode(' / ', $p[0]);
            } elseif (preg_match('~\((.+)\)$~', $t, $p)) $at[] = str_replace(',', '', $p[1]);
            elseif ($t !== '' && preg_replace('~^The ~', '', $t) !== preg_replace('~^The ~', '', $area)) $at[] = $t;
        }
        $out[$rate][$who][] = 'level ' . $lvl . ($at ? ': ' . implode('; ', array_map('trim', $at)) : '');
    }
    krsort($out, SORT_NUMERIC);
    $lines = [];
    foreach (array_reverse($out, true) as $rate => $mobs) { // the Mimic's 100% last
        $w = [];
        foreach ($mobs as $who => $ls) $w[] = $who . ' (' . implode(', or ', array_unique($ls)) . ')';
        $lines[] = '**' . $rate . ' drop: ' . implode(', ', $w);
    }
    return $lines;
}

function borghertz_page(string $text): string
{
    static $tpl = null, $keys = [];
    $body = wiki_template($text, 'Borghertz Quest');
    if ($body === null) return $text;
    $tpl = $tpl ?? (wiki_texts(['Template:Borghertz Quest'])['Template:Borghertz Quest'] ?? '');
    if (!preg_match('~<onlyinclude>(.*?)</onlyinclude>~s', $tpl, $m)) return $text; // moved: the page's own fields are still shown
    $f = wiki_fields($body);
    $t = $m[1];
    $link = fn(string $s): string => preg_match('~\[\[([^|\]]+)~', $s, $x) ? trim($x[1]) : trim($s);
    $slots = [];
    foreach (['hands', '2', '3'] as $i) {
        [$a, $k, $it] = $i === 'hands' ? ['hands area', 'hands key', 'hands item'] : ["area $i", "key $i", "item $i"];
        $area = $link($f[$a] ?? '');
        $area = BORGHERTZ_FIX[$area] ?? $area;
        $f[$a] = '[[' . $area . ']]';
        $slots[$i] = [$area, $link($f[$k] ?? ''), $link($f[$it] ?? '')];
    }
    $job = $link($f['job'] ?? '');
    $prev = $link($f['previous quest'] ?? '');
    $f['job'] = $job;
    foreach ($f as $k => $v) $t = str_replace('{{{' . $k . '}}}', $v, $t);
    $t = preg_replace('~^\{\{categorize\|.*$~m', '', $t);
    $t = str_replace('{{Quest Header|{{{1|}}}', "{{Quest Header\n| Job = $job", $t);
    $t = preg_replace('~^\|\s*AF\s*=.*\n~m', '', $t);
    $t = preg_replace('~^\|\s*Repeatable\s*=\s*af\s*$~m', '| Repeatable = Yes, see Vingijard after AF is complete', $t);
    $t = str_replace('Optional:<br>', 'Optional: ', $t);
    $t = preg_replace('~\ba (\[\[[AEIOU])~', 'an $1', $t);

    [$area, $key, $item] = $slots['hands'];
    $before = "==Information before you start==\n"
        . "*Be on $job (level 50+) as your main job when you talk to Guslam, with the quest $prev at least started.\n"
        . "*You can have only one Borghertz quest at a time, whatever the job. Finish it before you take the one for another job.\n"
        . "*Once you have the quest, you can change jobs: the $item steps can be done on any job, the coffer too. The two optional coffers need $job.\n"
        . "*Have with you: the $key (or Thief's Tools on a main job Thief), and 1,000 gil for Yin Pocanakhu if these are your first artifact hands.\n"
        . "*The fight is a level 55 notorious monster, so bring a party if you are in your 50s (see the tips below).\n";
    $t = preg_replace_callback('~^==\s*Walkthrough\s*==~m', fn($x) => $before . $x[0], $t, 1);

    $t .= "\n";
    foreach ($slots as $i => [$a, $k, $it]) {
        $keys[$k] = $keys[$k] ?? (wiki_texts([$k])[$k] ?? '');
        $t .= "==Coffer information: $a (" . ($i === 'hands' ? 'Old Gauntlets' : $it) . ")==\n";
        $z = BORGHERTZ_AREAS[$a] ?? null;
        foreach ($z['in'] ?? [] as $l) $t .= "*$l\n";
        $drops = borghertz_drops($keys[$k], $a);
        $t .= "*Key: $k" . ($drops ? ', dropped by:' : '') . "\n" . ($drops ? implode("\n", $drops) . "\n" : '');
        if ($z) {
            $t .= "*The coffer is at one of these spots:\n";
            foreach ($z['at'] as $map => $at) $t .= '**' . ($map === '' ? '' : "$map: ") . "$at\n";
        }
    }
    $t .= "==Tips for coffers==\n"
        . "*You can't open a coffer while you are invisible or weakened. Opening one takes off Sneak and Deodorize, so check what is near first.\n"
        . "*A coffer comes back about 5 minutes after it was opened, at any of its spots.\n"
        . "*With the quest active, the quest item comes before the normal loot. HorizonXI's 30 minute wait between coffers is only for normal loot.\n"
        . "*Only a main job Thief can pick the lock (Thief's Tools, Living Key or Skeleton Key). A failed try uses up the tool, and can leave you weakened or turn the coffer into a Mimic.\n"
        . "*A Mimic always drops the area's coffer key. It poisons, stuns and pulls you back when you run.\n"
        . "==Tips for Dark Spark==\n"
        . "*Level 55 Dark Knight bomb with about 8,500 HP. Any of the four torches at (F-8) on the first map spawns it.\n"
        . "*It casts Bio III, Drain and Aspir, uses Berserk often and may use Self-Destruct.\n"
        . "*A party of six can beat it at level 53. Most jobs can solo it at 70, and Ninja, Dragoon or Summoner at 60 with some difficulty.\n"
        . "*It resists magic damage, but enfeebling still works. Melee does better than nukes.\n"
        . "*It hates the whole party from the moment it spawns. After a wipe it attacks whoever in the party raises.\n"
        . "*After it dies, you have to wait 3 minutes before it can be spawned again. Everyone in the party who needs Shadow Flames can touch the torch after the one fight.\n";
    return $t;
}
