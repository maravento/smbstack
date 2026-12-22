<?php
/**
 * SMBreport JSON builder
 * FILE: tools/smbreport.php
 */

// Reads the NUL-delimited "size, path" list that smbreport.sh pipes in
// from find, and prints the JSON report. Uses SHARED_PATH, TOP_ROWS, TOP_FILES.

// Use the server time zone; an unknown zone keeps the PHP setting.
$system_zone = preg_replace('#^.*/zoneinfo/#', '', (string)@readlink('/etc/localtime'));
if (@timezone_open($system_zone)) date_default_timezone_set($system_zone);

$data = stream_get_contents(STDIN);
$parts = explode("\0", $data);
$pairs = intdiv(count($parts), 2);
$rows = array();
for ($i = 0; $i < $pairs; $i++) {
    $rows[] = array((float) $parts[$i * 2], $parts[$i * 2 + 1]);
}
$total_bytes = 0.0;
$by_ext = array();
$by_dir = array();
foreach ($rows as $row) {
    list($size, $path) = $row;
    $total_bytes += $size;
    $name = basename($path);
    $dot = strrpos($name, ".");
    $ext = ($dot === false || $dot === 0) ? "(none)"
        : strtolower(substr($name, $dot + 1));
    if (!isset($by_ext[$ext])) { $by_ext[$ext] = array(0.0, 0); }
    $by_ext[$ext][0] += $size;
    $by_ext[$ext][1]++;
    $dir = dirname($path);
    if (!isset($by_dir[$dir])) { $by_dir[$dir] = array(0.0, 0); }
    $by_dir[$dir][0] += $size;
    $by_dir[$dir][1]++;
}
$top = function ($map, $limit, $label) {
    uasort($map, function ($a, $b) { return $b[0] <=> $a[0]; });
    $out = array();
    foreach (array_slice($map, 0, $limit, true) as $key => $val) {
        $out[] = array($label => $key, "files" => $val[1],
            "bytes" => (int) $val[0]);
    }
    return $out;
};
usort($rows, function ($a, $b) { return $b[0] <=> $a[0]; });
$files = array();
foreach (array_slice($rows, 0, (int) getenv("TOP_FILES")) as $row) {
    $files[] = array("path" => $row[1], "bytes" => (int) $row[0]);
}
$report = array(
    "generated" => date("Y-m-d H:i:s"),
    "folder" => getenv("SHARED_PATH"),
    "total_files" => count($rows),
    "total_bytes" => (int) $total_bytes,
    "extensions" => $top($by_ext, (int) getenv("TOP_ROWS"), "name"),
    "folders" => $top($by_dir, (int) getenv("TOP_ROWS"), "path"),
    "files" => $files,
);
$json = json_encode($report, JSON_PRETTY_PRINT
    | JSON_UNESCAPED_SLASHES | JSON_INVALID_UTF8_SUBSTITUTE);
if ($json === false) { exit(1); }
echo $json, "\n";
exit(0);
