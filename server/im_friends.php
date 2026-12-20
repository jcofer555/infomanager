<?php
// InfoManager: friend location relay.
//
// Put this one file on any web server with PHP 7.4+ that your friends can reach (an always-on PC,
// an Unraid docker with PHP, cheap web hosting...). It needs to be able to create a folder next
// to itself (im_friends_data). Give your friends its URL and a group key you make up; everyone
// with the same key sees each other's zone and map square (like J-5).
//
// What it stores: character name, zone number, map square and the time, per group key. Nothing
// else (no IPs, no account). Entries older than 15 minutes are dropped. The key is only kept as
// a SHA-256 hash (the data file's name), so the data folder doesn't reveal it.
//
// POST what=highwind [&key=<group key>]                       -> the latest Highwind times
//                                                                 (saved by the optional Discord bot)
// POST key=<group key>&name=<character>&zone=<id>&grid=<J-5>  -> saves you, returns the list
// POST key=<group key>&name=<character>&off=1                  -> removes you, returns the list
// POST/GET key=<group key>                                     -> returns the list
// List lines: name <TAB> zone <TAB> grid <TAB> unix time
header('Content-Type: text/plain; charset=utf-8');
header('Cache-Control: no-store');

// Highwind times: the Discord bot in the Docker setup saves the TOD Bot's latest reply here.
// With HIGHWIND_PUBLIC=1 (the Docker default) anyone with the address can read them, no key.
if ((string)($_POST['what'] ?? $_GET['what'] ?? '') === 'highwind') {
    $hwKey = (string)($_POST['key'] ?? $_GET['key'] ?? '');
    if (getenv('HIGHWIND_PUBLIC') !== '1' && (strlen($hwKey) < 8 || strlen($hwKey) > 128)) {
        http_response_code(403);
        exit("bad key\n");
    }
    $hw = @file_get_contents((getenv('IM_DATA_DIR') ?: (__DIR__ . '/im_friends_data')) . '/highwind.txt');
    exit($hw === false ? '' : $hw);
}

$key = (string)($_POST['key'] ?? $_GET['key'] ?? '');
if (strlen($key) < 8 || strlen($key) > 128) {
    http_response_code(403);
    exit("bad key\n");
}

// Docker sets IM_DATA_DIR=/data (outside the web folder). Otherwise a folder next to this file.
$dir = getenv('IM_DATA_DIR') ?: (__DIR__ . '/im_friends_data');

if (!is_dir($dir)) {
    if (!@mkdir($dir, 0700, true)) {
        http_response_code(500);
        exit("cannot create data folder\n");
    }
    // Apache: never serve the data folder. (On nginx, deny /im_friends_data in the site config.)
    @file_put_contents($dir . '/.htaccess', "Require all denied\nDeny from all\n");
    @file_put_contents($dir . '/index.html', '');
}

$file = $dir . '/' . hash('sha256', $key) . '.json';
$fp = fopen($file, 'c+');
if ($fp === false) {
    http_response_code(500);
    exit("cannot open data file\n");
}
flock($fp, LOCK_EX);
$data = json_decode((string)stream_get_contents($fp), true);
if (!is_array($data)) {
    $data = [];
}

$now = time();
foreach ($data as $n => $e) {
    if (!is_array($e) || $now - (int)($e['t'] ?? 0) > 900) {
        unset($data[$n]);
    }
}

if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    $name = preg_replace('/[^A-Za-z]/', '', (string)($_POST['name'] ?? ''));
    $id = strtolower($name);
    if ($name !== '' && strlen($name) <= 16) {
        if ((string)($_POST['off'] ?? '') === '1') {
            unset($data[$id]);
        } else {
            $zone = (int)($_POST['zone'] ?? 0);
            $grid = preg_replace('/[^A-Z0-9\-]/', '', strtoupper((string)($_POST['grid'] ?? '')));
            if ($zone >= 0 && $zone < 1024 && strlen($grid) <= 6 && (isset($data[$id]) || count($data) < 200)) {
                $data[$id] = ['name' => $name, 'zone' => $zone, 'grid' => $grid, 't' => $now];
            }
        }
    }
}

ftruncate($fp, 0);
rewind($fp);
fwrite($fp, json_encode($data));
fflush($fp);
flock($fp, LOCK_UN);
fclose($fp);

foreach ($data as $e) {
    echo $e['name'], "\t", $e['zone'], "\t", $e['grid'], "\t", $e['t'], "\n";
}
