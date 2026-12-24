#!/usr/bin/env python3
"""Builds synth_data.lua (Synthesis tab): every crafting and desynthesis recipe on the HorizonXI wiki
(horizonffxi.wiki, CC BY-SA 4.0), from the {{Synthesis Recipe}} boxes on its item pages.
Usage:  python3 tools/update_synth.py synth_data.lua [pages.json]
pages.json (optional) is a saved copy of the pages: read if it exists, written if it doesn't."""
import html
import json
import os
import re
import sys
import time
import urllib.parse
import urllib.request

API = 'https://horizonffxi.wiki/w/api.php'
CRAFTS = ['Alchemy', 'Bonecraft', 'Clothcraft', 'Cooking', 'Goldsmithing', 'Leathercraft', 'Smithing', 'Woodworking']
CRYSTALS = ['Fire', 'Ice', 'Wind', 'Earth', 'Lightning', 'Water', 'Light', 'Dark']
OUT_OF_ERA = {'wotg', 'soa', 'rov', 'tvr', 'noera', 'afterera', 'abyssea'}  # classes the wiki hides these with


def api(**q):
    q['format'] = 'json'
    for t in range(5):
        try:
            req = urllib.request.Request(API, data=urllib.parse.urlencode(q).encode(),
                                         headers={'User-Agent': 'InfoManager-data/1.0'})
            with urllib.request.urlopen(req, timeout=90) as r:
                return json.load(r)
        except Exception as e:  # noqa: BLE001
            print('retry:', e, file=sys.stderr)
            time.sleep(2 + 4 * t)
    sys.exit('API request failed')


def texts(titles):
    out = {}
    for i in range(0, len(titles), 50):
        r = api(action='query', prop='revisions', rvprop='content', rvslots='main', titles='|'.join(titles[i:i + 50]))
        for p in r['query']['pages'].values():
            if 'revisions' in p:
                out[p['title']] = p['revisions'][0]['slots']['main']['*']
    return out


def fetch():
    titles, cont = [], {}
    while True:
        r = api(action='query', list='embeddedin', eititle='Template:Synthesis Recipe', einamespace=0, eilimit=500, **cont)
        titles += [m['title'] for m in r['query']['embeddedin']]
        cont = r.get('continue')
        if not cont:
            break
    return texts(titles + ['Template:Upcoming'])


def body_end(s, i):
    """Index just past the }} that closes the {{ at i (or the end)."""
    d = 0
    while i < len(s) - 1:
        two = s[i:i + 2]
        if two == '{{':
            d += 1
            i += 2
        elif two == '}}':
            d -= 1
            i += 2
            if d == 0:
                return i
        else:
            i += 1
    return len(s)


def fields(body):
    parts, cur, d, i = [], '', 0, 0
    while i < len(body):
        two = body[i:i + 2]
        if two in ('{{', '[['):
            d += 1
        elif two in ('}}', ']]'):
            d -= 1
        elif body[i] == '|' and d == 0:
            parts.append(cur)
            cur = ''
            i += 1
            continue
        else:
            cur += body[i]
            i += 1
            continue
        cur += two
        i += 2
    parts.append(cur)
    out = {}
    for p in parts[1:]:
        if '=' in p:
            k, v = p.split('=', 1)
            out[' '.join(k.lower().split())] = plain(v)
    return out


def plain(s):
    for _ in range(4):
        s = re.sub(r'\{\{[^{}]*\}\}', '', s)
    s = re.sub(r'\[\[(?:[^|\]]*\|)?([^\]]*)\]\]', r'\1', s)
    s = re.sub(r'<[^>]+>', '', s).replace("'''", '').replace("''", '')
    s = s.replace('}}', '').replace('{{', '')
    return ' '.join(html.unescape(s).replace('\u2019', "'").split())


def number(s, default=1):
    m = re.search(r'\d+', s or '')
    return int(m[0]) if m else default


def level(s):
    s = re.sub(r'\(.*?\)|\{.*?\}', '', s or '').strip('~ ')
    return s if re.search(r'\d', s) else '?'


def hidden_by_class(text, at):
    """True if the recipe at this spot sits inside a tag the wiki hides as out of era."""
    # Only tags opened in the same section and the same "| recipe N =" box count (many pages leave some unclosed).
    start = max([0] + [m.start() for m in re.finditer(r'^==[^=]|\|\s*recipe \d+\s*=', text[:at], re.M | re.I)])
    text, at = text[start:], at - start
    stack = []
    for m in re.finditer(r'<(/?)(span|div)\b([^>]*?)(/?)>', text[:at], re.I):
        if m[4]:
            continue
        if m[1]:
            for i in range(len(stack) - 1, -1, -1):
                if stack[i][0] == m[2].lower():
                    del stack[i:]
                    break
        else:
            c = re.search(r'class\s*=\s*["\']?([^"\'>]*)', m[3])
            stack.append((m[2].lower(), set((c[1] if c else '').lower().split())))
    return any(cl & OUT_OF_ERA for _, cl in stack)


def parse(pages, notes):
    released = set(re.findall(r'^\|\s*([\d.]+)\s*=\s*$', re.sub(r'<!--.*?-->', '', pages.get('Template:Upcoming', ''), flags=re.S), re.M))
    recipes = {}
    for title, raw in sorted(pages.items()):
        if title.startswith('Template:') or title == 'Tagging Out of Era Content':
            continue
        text = re.sub(r'<!--.*?(?:-->|\Z)|<nowiki>.*?</nowiki>', '', raw, flags=re.S)
        if re.search(r'\{\{\s*delete\s*[|}]', text, re.I):
            notes['delete pages'] = notes.get('delete pages', 0) + 1
            continue
        up = re.search(r'\{\{\s*Upcoming\s*(?:\|\s*([\d.]+))?\s*\}\}', text, re.I)
        soon = (up[1] or '?') if up and up[1] not in released else ''
        for m in re.finditer(r'\{\{\s*Synthesis Recipe\s*(?=[|}\n])', text, re.I):
            f = fields(text[m.start() + 2:body_end(text, m.start()) - 2])

            def skip(why):
                notes[why] = notes.get(why, 0) + 1
                notes.setdefault('_' + why, []).append(title)
            craft = f.get('craft', '').capitalize()
            if craft not in CRAFTS:
                skip('craft ' + (craft or 'missing'))
                continue
            if hidden_by_class(text, m.start()):
                skip('out of era')
                continue

            def name(v):
                return title if v.lower() == 'this' else (v[:1].upper() + v[1:])
            result = name(f.get('result', ''))
            crystal = re.sub(r'\s*crystal$', '', f.get('crystal', ''), flags=re.I).capitalize()
            ing = {}
            for i in range(1, 9):
                keys = ['ingredient'] if i == 1 else []
                n = next((f[k] for k in keys + ['ingredient %d' % i] if f.get(k)), '')
                if not n:
                    continue
                q = next((f[k] for k in (['ingredient quantity'] if i == 1 else []) +
                          ['ingredient %d quantity' % i, 'ingredient quantity %d' % i] if f.get(k)), '1')
                n = name(n)
                ing[n] = ing.get(n, 0) + number(q)
            if not result or '?' in result or crystal not in CRYSTALS or not ing or any('?' in n for n in ing):
                skip('incomplete')
                continue
            if sum(ing.values()) > 8:
                skip('more than 8 ingredients')
                continue
            ny = number(f.get('yield'))
            hq, pn, py = [], result, ny
            for i in (1, 2, 3):
                a = 'hq' if i == 1 else 'hq %d' % i
                n, y = f.get(a + ' result', ''), f.get(a + ' yield', '')
                if i == 1:
                    n, y = n or f.get('hq 1 result', ''), y or f.get('hq 1 yield', '')
                x = re.fullmatch(r'(.+?) x ?(\d+)', n)  # "Mythril Nugget x 4"
                if x:
                    n, y = x[1], y or x[2]
                n = '?' if n.startswith('?') else n
                n = result + ' ' + n if re.fullmatch(r'\+\d', n) else (name(n) if n else pn)
                y = number(y, py)
                hq.append((n, y))
                pn, py = n, y
            if all(h == (result, ny) for h in hq):
                hq = []
            sub = []
            for a in ('subcraft', 'subcraft 2', 'subcraft 3'):
                if f.get(a, '').capitalize() in CRAFTS:
                    sub.append((f[a].capitalize(), level(f.get(a + ' cap'))))
            de = (len(ing) == 1 and sum(ing.values()) == 1 and
                  (crystal == 'Lightning' or (title in ing and title != result)))
            r = dict(n=result, y=ny, c=craft, l=level(f.get('cap')), x=crystal, i=sorted(ing.items(), key=lambda e: 0),
                     h=hq, s=sub, t=f.get('crafting tool') or f.get('tool') or f.get('key item') or '', d=de, u=soon, own=(title == result))
            key = (result.lower(), craft, crystal, tuple(sorted((k.lower(), v) for k, v in ing.items())))
            old = recipes.get(key)
            # The same recipe is on the page of its result and of its HQ results: keep the fullest one,
            # the result's own page first.
            rank = (r['own'], len(r['h']) > 0, r['l'] != '?', len(r['s']))
            if old is None or rank > old['rank']:
                r['rank'] = rank
                if old is not None and not old['u']:
                    r['u'] = ''
                recipes[key] = r
            elif not soon:
                old['u'] = ''
    return sorted(recipes.values(), key=lambda r: (r['n'].lower(), r['d'], r['c'], number(r['l'], 999), r['x'], r['i']))


def lua(s):
    return '"' + str(s).replace('\\', '\\\\').replace('"', '\\"').replace('\n', ' ') + '"'


def pairs(v):
    return '{' + ','.join('{%s,%s}' % (lua(a), b if isinstance(b, int) else lua(b)) for a, b in v) + '}'


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else 'synth_data.lua'
    cache = sys.argv[2] if len(sys.argv) > 2 else None
    if cache and os.path.exists(cache):
        with open(cache, encoding='utf8') as fh:
            pages = json.load(fh)
    else:
        pages = fetch()
        if cache:
            with open(cache, 'w', encoding='utf8') as fh:
                json.dump(pages, fh)
    notes = {}
    rec = parse(pages, notes)
    lines = ['-- Synthesis recipes generated from the HorizonXI wiki (horizonffxi.wiki), CC BY-SA 4.0.',
             '-- Built by tools/update_synth.py. n result, y yield, c craft, l level cap, s subcrafts, x crystal,',
             '-- i ingredients, h HQ1-3 results, t tool / key item, d desynthesis, u patch it is coming in.', 'return {']
    for r in rec:
        s = '{n=%s,y=%d,c=%s,l=%s,x=%s,i=%s' % (lua(r['n']), r['y'], lua(r['c']), lua(r['l']), lua(r['x']), pairs(r['i']))
        if r['s']:
            s += ',s=' + pairs(r['s'])
        if r['h']:
            s += ',h=' + pairs(r['h'])
        if r['t']:
            s += ',t=' + lua(r['t'])
        if r['d']:
            s += ',d=true'
        if r['u']:
            s += ',u=' + lua(r['u'])
        lines.append(s + '},')
    text = '\n'.join(lines + ['}', ''])
    old = None
    if os.path.exists(out):
        with open(out, encoding='utf8') as fh:
            old = fh.read().count('\n{n=')
    print({k: v for k, v in notes.items() if k[0] != '_'}, file=sys.stderr)
    # A wiki outage must not wipe the data.
    if len(rec) < 2500 or (old and len(rec) < old * 0.8):
        sys.exit('%s: only %d recipes (old %s), not written' % (out, len(rec), old))
    with open(out, 'w', encoding='utf8', newline='\n') as fh:
        fh.write(text)
    print('%s: %d recipes (old %s)' % (out, len(rec), old), file=sys.stderr)
    return notes


if __name__ == '__main__':
    main()
