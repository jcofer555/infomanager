<?php
// Shared helpers for InfoManager's data builders (tools/update_*.php): HorizonXI wiki API calls,
// page lists, wikitext in batches, template fields and Lua output. Wiki text is CC BY-SA 4.0.
declare(strict_types=1);

const WIKI_API = 'https://horizonffxi.wiki/w/api.php';

function wiki_api(array $q): array
{
    $q['format'] = 'json';
    $url = WIKI_API . '?' . http_build_query($q);
    for ($try = 0; $try < 5; $try++) {
        $ctx = stream_context_create(['http' => ['timeout' => 90, 'header' => "User-Agent: InfoManager-data/1.0\r\n"]]);
        $body = @file_get_contents($url, false, $ctx);
        if ($body !== false) {
            $j = json_decode($body, true);
            if (is_array($j)) return $j;
        }
        sleep(2 + $try * 4);
    }
    fwrite(STDERR, "API request failed: $url\n");
    exit(1);
}

// Page titles in a category (main namespace by default), sorted.
function wiki_category(string $cat, int $ns = 0): array
{
    $out = [];
    $cont = [];
    do {
        $r = wiki_api(['action' => 'query', 'list' => 'categorymembers', 'cmtitle' => 'Category:' . $cat,
            'cmlimit' => 500, 'cmnamespace' => $ns] + $cont);
        foreach ($r['query']['categorymembers'] ?? [] as $m) $out[] = $m['title'];
        $cont = $r['continue'] ?? [];
    } while ($cont);
    sort($out, SORT_STRING);
    return array_values(array_unique($out));
}

// [title => wikitext] for many pages, 50 per request; redirects followed (keyed by the asked title).
function wiki_texts(array $titles): array
{
    $out = [];
    foreach (array_chunk(array_values($titles), 50) as $chunk) {
        $r = wiki_api(['action' => 'query', 'prop' => 'revisions', 'rvprop' => 'content', 'rvslots' => 'main',
            'redirects' => 1, 'titles' => implode('|', $chunk)]);
        $map = [];
        foreach ($r['query']['normalized'] ?? [] as $n) $map[$n['to']] = $n['from'];
        foreach ($r['query']['redirects'] ?? [] as $n) $map[$n['to']] = $map[$n['from']] ?? $n['from'];
        foreach ($r['query']['pages'] ?? [] as $p) {
            $t = $p['revisions'][0]['slots']['main']['*'] ?? null;
            if ($t === null) continue;
            $out[$map[$p['title']] ?? $p['title']] = $t;
        }
    }
    return $out;
}

// Rendered HTML of one page.
function wiki_html(string $title): string
{
    $r = wiki_api(['action' => 'parse', 'page' => $title, 'prop' => 'text', 'disablelimitreport' => 1]);
    return $r['parse']['text']['*'] ?? '';
}

// The first {{Name ...}} template's body (nested templates kept), or null.
function wiki_template(string $text, string $name): ?string
{
    if (!preg_match('~\{\{\s*' . preg_quote($name, '~') . '\s*(\||\}\}|\n)~i', $text, $m, PREG_OFFSET_CAPTURE)) return null;
    $start = $m[0][1];
    $depth = 0;
    $len = strlen($text);
    for ($i = $start; $i < $len - 1; $i++) {
        if ($text[$i] === '{' && $text[$i + 1] === '{') { $depth++; $i++; continue; }
        if ($text[$i] === '}' && $text[$i + 1] === '}') {
            $depth--; $i++;
            if ($depth === 0) return substr($text, $start + 2, $i - 1 - ($start + 2));
        }
    }
    return null;
}

// Template body -> [lowercase field => raw value]; splits on | outside nested {{ }} and [[ ]].
function wiki_fields(string $body): array
{
    $parts = [];
    $cur = '';
    $d1 = 0; $d2 = 0;
    $len = strlen($body);
    for ($i = 0; $i < $len; $i++) {
        $two = substr($body, $i, 2);
        if ($two === '{{') { $d1++; $cur .= $two; $i++; continue; }
        if ($two === '}}') { $d1--; $cur .= $two; $i++; continue; }
        if ($two === '[[') { $d2++; $cur .= $two; $i++; continue; }
        if ($two === ']]') { $d2--; $cur .= $two; $i++; continue; }
        if ($body[$i] === '|' && $d1 === 0 && $d2 === 0) { $parts[] = $cur; $cur = ''; continue; }
        $cur .= $body[$i];
    }
    $parts[] = $cur;
    array_shift($parts); // template name
    $out = [];
    $n = 0;
    foreach ($parts as $p) {
        if (preg_match('~^\s*([^=\n]+?)\s*=(.*)$~s', $p, $m)) $out[strtolower(trim($m[1]))] = trim($m[2]);
        else $out[(string)(++$n)] = trim($p);
    }
    return $out;
}

// Wiki markup -> plain text: links to their text, templates dropped, tags and bold/italic stripped.
function wiki_plain(string $s): string
{
    $s = preg_replace('~<!--.*?-->~s', '', $s);
    $s = preg_replace('~<ref[^>]*/>|<ref.*?</ref>~s', '', $s);
    $s = preg_replace('~<br\s*/?>~i', ' ', $s);
    for ($k = 0; $k < 5; $k++) $s = preg_replace('~\{\{[^{}]*\}\}~s', '', $s);
    $s = preg_replace('~\[\[(?:[^|\]]*\|)?([^\]]*)\]\]~', '$1', $s);
    $s = preg_replace('~\[https?://\S+\s+([^\]]+)\]~', '$1', $s);
    $s = preg_replace('~<[^>]+>~', '', $s);
    $s = str_replace(["'''", "''"], '', $s);
    $s = html_entity_decode($s, ENT_QUOTES | ENT_HTML5, 'UTF-8');
    return trim(preg_replace('~[ \t]+~', ' ', $s));
}

// Lua string literal.
function lua_str(string $s): string
{
    return '"' . strtr($s, ['\\' => '\\\\', '"' => '\\"', "\n" => '\\n', "\r" => '']) . '"';
}

// Writes $text to $path only if it looks complete: at least $minEntries entries, and not under
// 80% of the old file's count (a wiki outage must not wipe the data). Counts lines starting with $marker.
function write_checked(string $path, string $text, int $count, int $minEntries, ?int $oldCount): void
{
    if ($count < $minEntries || ($oldCount !== null && $count < $oldCount * 0.8)) {
        fwrite(STDERR, "$path: only $count entries (old $oldCount), not written\n");
        exit(2);
    }
    file_put_contents($path, $text);
    fwrite(STDERR, "$path: $count entries (old " . ($oldCount ?? '?') . ")\n");
}
