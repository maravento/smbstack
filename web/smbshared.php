<?php
// maravento.com
//
////////////////////////////////////////////////////////////////////////////////
//
// smbstack - Shared Folder Browser
// FILE: web/smbshared.php
// https://github.com/maravento/smbstack
//
////////////////////////////////////////////////////////////////////////////////

// Use the server time zone; an unknown zone keeps the PHP setting.
$system_zone = preg_replace('#^.*/zoneinfo/#', '', (string)@readlink('/etc/localtime'));
if (@timezone_open($system_zone)) date_default_timezone_set($system_zone);

// CSRF protection: no login is required by design (this is a guest-access
// LAN share), but every state-changing form still carries a per-session
// token so a POST can only succeed if it was actually loaded from this
// page first — not auto-submitted from an unrelated site in the visitor's
// browser (CSRF). This adds no friction: the session/token are issued
// silently, nobody is asked to authenticate.
session_start();
if (empty($_SESSION['csrf_token'])) {
    $_SESSION['csrf_token'] = bin2hex(random_bytes(32));
}
$csrf_token = $_SESSION['csrf_token'];

function csrf_valid() {
    return isset($_POST['csrf_token'], $_SESSION['csrf_token'])
        && hash_equals($_SESSION['csrf_token'], $_POST['csrf_token']);
}

$base_path = '';
$env_file  = '/etc/smbstack/smbstack.env';
if (file_exists($env_file)) {
    foreach (file($env_file, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $line) {
        if (strpos($line, 'SHARED_PATH=') === 0) {
            $base_path = str_replace(array('"', "'"), "", trim(substr($line, strlen('SHARED_PATH='))));
            break;
        }
    }
}
if (!$base_path || !is_dir($base_path)) {
    http_response_code(500);
    die('<meta charset="utf-8"><p data-i18n="notConfigured">Shared folder not configured. Check /etc/smbstack/smbstack.env</p><script src="/i18n.js"></script>');
}

// Audit log writer
function get_client_ip() {
    // Only honor client-supplied IP headers if the direct connection
    // comes from a known/trusted source (e.g. a local Cloudflare Tunnel
    // via cloudflared, whose requests arrive from 127.0.0.1). Configure
    // trusted IPs in smbstack.env as TRUSTED_PROXIES="127.0.0.1,..."
    $remote_addr = $_SERVER['REMOTE_ADDR'] ?? '0.0.0.0';

    $trusted_proxies = array();
    $env_file = '/etc/smbstack/smbstack.env';
    if (file_exists($env_file)) {
        foreach (file($env_file, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $line) {
            if (strpos($line, 'TRUSTED_PROXIES=') === 0) {
                $value = str_replace(array('"', "'"), "", trim(substr($line, strlen('TRUSTED_PROXIES='))));
                $trusted_proxies = array_filter(array_map('trim', explode(',', $value)));
                break;
            }
        }
    }

    if (in_array($remote_addr, $trusted_proxies, true)) {
        $forwarded = $_SERVER['HTTP_CF_CONNECTING_IP'] ?? $_SERVER['HTTP_X_FORWARDED_FOR'] ?? null;
        if ($forwarded !== null) {
            // X-Forwarded-For may contain a comma-separated chain; take the first entry
            $first = trim(explode(',', $forwarded)[0]);
            if (filter_var($first, FILTER_VALIDATE_IP)) {
                return $first;
            }
        }
    }

    return $remote_addr;
}

function write_audit($action, $file_path) {
    $log_file  = '/var/log/samba/log.audit';
    $timestamp = (new DateTime())->format('Y-m-d\TH:i:s.uP');
    $ip        = get_client_ip();
    $user      = 'www-data';
    $share     = 'compartida';
    $env_file  = '/etc/smbstack/smbstack.env';
    if (file_exists($env_file)) {
        foreach (file($env_file, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $line) {
            if (strpos($line, 'SHARED_NAME=') === 0) {
                $share = str_replace(array('"', "'"), "", trim(substr($line, strlen('SHARED_NAME='))));
                break;
            }
        }
    }
    $file_path = str_replace(["\r", "\n"], '', $file_path);
    $entry = "$timestamp $user smbd_audit: $ip|$user|$share|$action|ok|$file_path\n";
    if (file_put_contents($log_file, $entry, FILE_APPEND | LOCK_EX) === false) {
        error_log("smbstack: failed to write audit log entry to $log_file");
    }
}

// Stamps a recycled item with the current time, the same way Samba's
// "recycle:touch = yes" does, so the weekly cleanup counts days spent in
// the bin instead of the item's own age. Recursive: a recycled folder
// carries its contents with it.
function recycle_touch($path) {
    if (is_link($path)) return;
    @touch($path);
    if (is_dir($path)) {
        $items = @scandir($path);
        if ($items === false) return;
        foreach ($items as $item) {
            if ($item === '.' || $item === '..') continue;
            recycle_touch($path . DIRECTORY_SEPARATOR . $item);
        }
    }
}

// Blocks known script/executable extensions by checking the real extension
// of the final (already-trimmed) filename, rather than a regex lookahead
// that can be bypassed with a trailing space before the extension.
function strip_dangerous_extension($name) {
    $name = trim($name, '. ');
    if ($name === '') return $name;
    $ext = strtolower(pathinfo($name, PATHINFO_EXTENSION));
    $blocked = [
        'php', 'php1', 'php2', 'php3', 'php4', 'php5', 'php6', 'php7', 'php8', 'php9',
        'phtml', 'pht', 'phar', 'cgi', 'pl', 'asp', 'aspx', 'jsp', 'sh',
        'exe', 'bat', 'cmd', 'com', 'vbs', 'wsf', 'wsh', 'au3', 'reg', 'sys', 'js', 'py',
        'htaccess', 'htm', 'html', 'shtml', 'svg', 'xml',
    ];
    if (in_array($ext, $blocked, true)) {
        $name .= '.txt';
    }
    return $name;
}

$request   = isset($_GET['path']) ? $_GET['path'] : '';
$request   = ltrim(preg_replace('/[\x00-\x1F]/', '', $request), '/');
$base_real = realpath($base_path);
$full_path = realpath($base_path . '/' . $request);

// .recycle is hidden from the listing/size calculations below (it holds
// other users' deleted files) — it must not be reachable by navigating
// straight to it either, or the "hidden" bin is hidden in name only.
$recycle_real = $base_real . DIRECTORY_SEPARATOR . '.recycle';
if (!$full_path
    || ($full_path !== $base_real && strpos($full_path, $base_real . DIRECTORY_SEPARATOR) !== 0)
    || !is_dir($full_path)
    || $full_path === $recycle_real
    || strpos($full_path, $recycle_real . DIRECTORY_SEPARATOR) === 0) {
    $full_path = $base_real;
    $request   = '';
}

// Every alias of the same directory ("", ".", "child/..") must carry the
// same depth. The handlers below derive it from $request, so rebuild it
// from the validated real path instead of the raw parameter.
$request = $full_path === $base_real
    ? ''
    : substr($full_path, strlen($base_real) + 1);
$in_subdir = $request !== '';

function upload_directory($base, $relative, $create) {
    if (!is_string($relative)) return false;
    if ($relative === '') return $create ? false : $base;
    foreach (explode('/', $relative) as $part) {
        if ($part === '' || $part[0] === '.' || strlen($part) > 255
            || trim($part) !== $part || strpos($part, '\\') !== false
            || preg_match('/[\x00-\x1F\x7F]/', $part)) return false;
        $base .= '/' . $part;
        if (is_link($base)) return false;
        if (is_dir($base)) continue;
        if (!$create || !@mkdir($base, 0775)) return false;
        chmod($base, 02775);
        @chgrp($base, 'sambashare');
        write_audit('mkdirat', $base);
    }
    return $base;
}

// Upload handler
$upload_msg = '';
if ($_SERVER['REQUEST_METHOD'] === 'POST' && (isset($_FILES['upload']) || isset($_POST['upload_tree']))) {
    if (!csrf_valid()) {
        header('Location: ?path=' . urlencode($request) . '&msg=csrf_error');
        exit;
    }
    $upload_depth = $request === '' ? 0 : substr_count(trim($request, '/'), '/') + 1;
    if ($upload_depth < 1) {
        header('Location: ?path=' . urlencode($request) . '&msg=root_locked');
        exit;
    }
    $tree = isset($_POST['upload_tree']);
    $files = $_FILES['upload'] ?? [];
    $count = isset($files['name']) ? (is_array($files['name']) ? count($files['name']) : 1) : 0;
    $succeeded = 0;
    $failed    = 0;
    $skipped   = 0;
    if ($tree) {
        $manifest = json_decode(is_string($_POST['upload_tree']) ? $_POST['upload_tree'] : '', true);
        if (!is_array($manifest['directories'] ?? null) || !is_array($manifest['parents'] ?? null)
            || count($manifest['parents']) !== $count) {
            header('Location: ?path=' . urlencode($request) . '&msg=tree_limit');
            exit;
        }
        foreach ($manifest['directories'] as $directory) {
            if (upload_directory($full_path, $directory, true) === false) {
                $failed++;
            } else {
                $succeeded++;
            }
        }
    }
    for ($i = 0; $i < $count; $i++) {
        $tmp_name  = is_array($files['tmp_name']) ? $files['tmp_name'][$i] : $files['tmp_name'];
        $orig_name = is_array($files['name'])     ? $files['name'][$i]     : $files['name'];
        $error     = is_array($files['error'])    ? $files['error'][$i]    : $files['error'];
        if ($error !== UPLOAD_ERR_OK) { $failed++; continue; }
        $orig_name = basename($orig_name);
        $safe_name = preg_replace('/[^\p{L}\p{M}\p{N}._\- ]/u', '_', $orig_name);
        if ($safe_name === null) $safe_name = '';
        $safe_name = strip_dangerous_extension($safe_name);
        if ($safe_name === '') $safe_name = 'upload_' . time() . '_' . $i;
        $parent = $tree ? upload_directory($full_path, $manifest['parents'][$i] ?? null, false) : $full_path;
        if ($parent === false) { $failed++; continue; }
        $target = $parent . '/' . $safe_name;
        if (file_exists($target) || is_link($target)) {
            $skipped++;
            continue;
        }
        $uploaded = false;
        if ($tree) {
            $input = is_uploaded_file($tmp_name) ? fopen($tmp_name, 'rb') : false;
            if ($input !== false) {
                $output = @fopen($target, 'xb');
                if ($output !== false) {
                    $copied = stream_copy_to_stream($input, $output);
                    $closed = fclose($output);
                    $uploaded = $closed && $copied === fstat($input)['size'];
                    if (!$uploaded) unlink($target);
                } elseif (file_exists($target) || is_link($target)) {
                    fclose($input);
                    $skipped++;
                    continue;
                }
                fclose($input);
            }
        } else {
            $uploaded = move_uploaded_file($tmp_name, $target);
        }
        if ($uploaded) {
            chmod($target, 0664);
            @chgrp($target, 'sambashare');
            write_audit('pwrite', $target);
            $succeeded++;
        } else {
            $failed++;
        }
    }
    // PHP drops the files over max_file_uploads without an error
    if (!$tree) {
        $failed += max(0, (int) ($_POST['upload_count'] ?? 0) - $count);
    }
    if ($tree) {
        $upload_msg = $failed > 0 || $skipped > 0
            ? ($succeeded > 0 ? 'tree_partial' : ($failed > 0 ? 'tree_error' : 'upload_exists'))
            : ($succeeded > 0 ? 'tree_success' : 'tree_error');
    } elseif ($succeeded > 0 && $failed === 0 && $skipped === 0) {
        $upload_msg = 'success';
    } elseif ($succeeded === 0 && $failed === 0 && $skipped > 0) {
        $upload_msg = 'upload_exists';
    } elseif ($succeeded === 0) {
        $upload_msg = 'error';
    } else {
        $upload_msg = 'partial';
    }
    header('Location: ?path=' . urlencode($request) . '&msg=' . $upload_msg);
    exit;
}

// Mkdir handler
if ($_SERVER['REQUEST_METHOD'] === 'POST' && isset($_POST['mkdir'])) {
    if (!csrf_valid()) {
        header('Location: ?path=' . urlencode($request) . '&msg=csrf_error');
        exit;
    }
    $mkdir_depth = $request === '' ? 0 : substr_count(trim($request, '/'), '/') + 1;
    if ($mkdir_depth < 1) {
        header('Location: ?path=' . urlencode($request) . '&msg=root_locked');
        exit;
    }
    $dir_name = basename(trim($_POST['mkdir']));
    $dir_name = preg_replace('/[^\p{L}\p{M}\p{N}._\- ]/u', '_', $dir_name);
    if ($dir_name === null) {
        header('Location: ?path=' . urlencode($request) . '&msg=error');
        exit;
    }
    $dir_name = trim($dir_name, '. ');
    if ($dir_name === '') {
        header('Location: ?path=' . urlencode($request) . '&msg=error');
        exit;
    }
    $target = $full_path . '/' . $dir_name;
    if (file_exists($target)) {
        header('Location: ?path=' . urlencode($request) . '&msg=exists');
        exit;
    }
    if (mkdir($target, 0775)) {
        chmod($target, 02775);
        @chown($target, 'www-data');
        @chgrp($target, 'sambashare');
        write_audit('mkdirat', $target);
        $mkdir_msg = 'success';
    } else {
        $mkdir_msg = 'error';
    }
    header('Location: ?path=' . urlencode($request) . '&msg=mkdir_' . $mkdir_msg);
    exit;
}

// New file handler (create an empty or text-seeded file directly, no local upload needed)
if ($_SERVER['REQUEST_METHOD'] === 'POST' && isset($_POST['newfile'])) {
    if (!csrf_valid()) {
        header('Location: ?path=' . urlencode($request) . '&msg=csrf_error');
        exit;
    }
    $newfile_depth = $request === '' ? 0 : substr_count(trim($request, '/'), '/') + 1;
    if ($newfile_depth < 1) {
        header('Location: ?path=' . urlencode($request) . '&msg=root_locked');
        exit;
    }
    $file_name = basename(trim($_POST['newfile']));
    $file_name = preg_replace('/[^\p{L}\p{M}\p{N}._\- ]/u', '_', $file_name);
    if ($file_name === null) {
        header('Location: ?path=' . urlencode($request) . '&msg=error');
        exit;
    }
    // Same dangerous-extension guard as the upload handler, so a "new file"
    // can't be used to plant executable/script content either.
    $file_name = strip_dangerous_extension($file_name);
    if ($file_name === '') {
        header('Location: ?path=' . urlencode($request) . '&msg=error');
        exit;
    }
    $target = $full_path . '/' . $file_name;
    if (file_exists($target) || is_link($target)) {
        header('Location: ?path=' . urlencode($request) . '&msg=newfile_exists');
        exit;
    }
    $content = isset($_POST['newfile_content']) ? (string) $_POST['newfile_content'] : '';
    if (file_put_contents($target, $content) !== false) {
        chmod($target, 0664);
        @chgrp($target, 'sambashare');
        write_audit('pwrite', $target);
        $newfile_msg = 'success';
    } else {
        $newfile_msg = 'error';
    }
    header('Location: ?path=' . urlencode($request) . '&msg=newfile_' . $newfile_msg);
    exit;
}

// Recycle handler
//
// Layout: .recycle/www-data/<YYYYMMDD>/<original relative path>
// The date subfolder follows the one smbwatch uses
// (.recycle/smbwatch/YYYYMMDD), and the original relative path is preserved underneath it (same idea as Samba's
// recycle:keeptree) so a file from LOCALSEND/foto.jpg ends up at
// .recycle/www-data/20260622/LOCALSEND/foto.jpg instead of losing its
// folder context.
if ($_SERVER['REQUEST_METHOD'] === 'POST' && isset($_POST['recycle'])) {
    if (!csrf_valid()) {
        header('Location: ?path=' . urlencode($request) . '&msg=csrf_error');
        exit;
    }
    $item_rel  = ltrim(preg_replace('/[\x00-\x1F]/', '', $_POST['recycle']), '/');
    $item_full = realpath($base_path . '/' . $item_rel);
    $inside_recycle = $item_full && ($item_full === $recycle_real
                      || strpos($item_full, $recycle_real . DIRECTORY_SEPARATOR) === 0);

    // Don't allow recycling something that is already inside .recycle
    // (e.g. moving another channel's already-deleted file into ours).
    if (!$inside_recycle && $item_full && strpos($item_full, $base_real . DIRECTORY_SEPARATOR) === 0) {
        // Protect root-level items (files and directories)
        $rel_from_base = substr($item_full, strlen($base_real)); // anchor to real prefix
        $depth = substr_count($rel_from_base, DIRECTORY_SEPARATOR);
        if ($depth <= 1) {
            $recycle_msg = 'protected';
        } else {
            // keeptree: mirror the item's original subfolder path under
            // today's date folder, e.g. "LOCALSEND/foto.jpg" ->
            // .recycle/www-data/20260622/LOCALSEND/foto.jpg
            $item_parent = dirname(ltrim($rel_from_base, '/'));
            $dest_rel    = '.recycle/www-data/' . date('Ymd')
                           . ($item_parent === '.' ? '' : '/' . $item_parent);
            $dest_dir    = $base_real;
            foreach (array_filter(explode('/', $dest_rel), 'strlen') as $part) {
                $dest_dir .= DIRECTORY_SEPARATOR . $part;
                if (is_link($dest_dir) || (file_exists($dest_dir) && !is_dir($dest_dir))) {
                    $dest_dir = false;
                    break;
                }
                if (!is_dir($dest_dir) && !mkdir($dest_dir, 0775)) {
                    $dest_dir = false;
                    break;
                }
            }
            if ($dest_dir === false) {
                $recycle_msg = 'error';
                header('Location: ?path=' . urlencode(dirname($item_rel) === '.' ? '' : dirname($item_rel)) . '&msg=error');
                exit;
            }

            $dest = $dest_dir . '/' . basename($item_full);
            if (file_exists($dest) || is_link($dest)) {
                $dest .= '_' . time();
                $dest_base = $dest;
                $version = 1;
                while (file_exists($dest) || is_link($dest)) {
                    $dest = $dest_base . '_' . $version++;
                }
            }

            if (!rename($item_full, $dest)) {
                $recycle_msg = 'error';
            } else {
                @chgrp($dest, 'www-data');
                @chmod($dest, is_dir($dest) ? 0775 : 0664);
                recycle_touch($dest);
                write_audit('unlinkat', $item_full);
                $recycle_msg = 'recycled';
            }
        }
    } else {
        $recycle_msg = 'error';
    }
    $back = dirname($item_rel) === '.' ? '' : dirname($item_rel);
    header('Location: ?path=' . urlencode($back) . '&msg=' . $recycle_msg);
    exit;
}

$msg = isset($_GET['msg']) ? $_GET['msg'] : '';
$allowed_msgs = ['success', 'partial', 'recycled', 'protected', 'root_locked', 'mkdir_success', 'mkdir_error', 'newfile_success', 'newfile_error', 'exists', 'newfile_exists', 'upload_exists', 'csrf_error', 'error', 'tree_success', 'tree_partial', 'tree_error', 'tree_limit'];
if (!in_array($msg, $allowed_msgs, true)) $msg = '';

$parts = $in_subdir ? explode('/', trim($request, '/')) : [];

$items = scandir($full_path);
if ($items === false) {
    http_response_code(500);
    die('<meta charset="utf-8"><p data-i18n="cannotReadDir">Unable to read directory.</p><script src="/i18n.js"></script>');
}
$dirs  = [];
$files = [];

foreach ($items as $item) {
    if ($item === '.' || $item === '..') continue;
    if ($item[0] === '.') continue;
    if ($item === '.recycle') continue;
    $item_path = $full_path . '/' . $item;
    if (is_dir($item_path)) $dirs[]  = $item;
    else                     $files[] = $item;
}
sort($dirs);
sort($files);

function format_size($bytes) {
    if ($bytes >= 1073741824) return number_format($bytes / 1073741824, 2) . ' GB';
    if ($bytes >= 1048576)    return number_format($bytes / 1048576, 2) . ' MB';
    if ($bytes >= 1024)       return number_format($bytes / 1024, 2) . ' KB';
    return $bytes . ' B';
}

function get_icon($name) {
    $ext = strtolower(pathinfo($name, PATHINFO_EXTENSION));
    $map = [
        'pdf' => '📄', 'doc' => '📝', 'docx' => '📝', 'xls' => '📊', 'xlsx' => '📊',
        'ppt' => '📋', 'pptx' => '📋', 'txt' => '📃', 'zip' => '📦', 'rar' => '📦',
        '7z'  => '📦', 'tar' => '📦', 'gz'  => '📦', 'jpg' => '🖼️', 'jpeg' => '🖼️',
        'png' => '🖼️', 'gif' => '🖼️', 'svg' => '🖼️', 'mp4' => '🎬', 'mkv'  => '🎬',
        'avi' => '🎬', 'mp3' => '🎵', 'wav' => '🎵', 'sh'  => '⚙️', 'py'   => '🐍',
        'js'  => '📜', 'html'=> '🌐', 'css' => '🎨',
    ];
    return isset($map[$ext]) ? $map[$ext] : '📎';
}

$total_files = count($files);
$total_dirs  = count($dirs);

// The recursive size below is purely informational (quota enforcement
// happens independently in smbwatch.sh's own du -sb checks), so a short
// cache is an acceptable trade-off against walking a potentially huge
// subtree on every single page load. TTL, not mtime-based: content changes
// deep in the tree don't update this folder's own mtime, so an mtime check
// would not detect them and could serve a stale total indefinitely.
define('SIZE_CACHE_DIR', '/var/www/smbstack/.size_cache');
define('SIZE_CACHE_TTL', 30);

function get_cached_total_size($path) {
    $cache_file = SIZE_CACHE_DIR . '/' . md5($path) . '.cache';
    $cached = @file_get_contents($cache_file);
    if ($cached === false) return null;
    $parts = explode('|', $cached, 2);
    $size  = isset($parts[0]) ? (int)$parts[0] : 0;
    $ts    = isset($parts[1]) ? (int)$parts[1] : 0;
    return (time() - $ts < SIZE_CACHE_TTL) ? $size : null;
}

function set_cached_total_size($path, $size) {
    if (!is_dir(SIZE_CACHE_DIR)) @mkdir(SIZE_CACHE_DIR, 0700, true);
    $cache_file = SIZE_CACHE_DIR . '/' . md5($path) . '.cache';
    @file_put_contents($cache_file, $size . '|' . time(), LOCK_EX);
}

$total_size = get_cached_total_size($full_path);
if ($total_size === null) {
    $total_size = 0;
    $rdi = new RecursiveDirectoryIterator($full_path, RecursiveDirectoryIterator::SKIP_DOTS);
    // Prune .recycle from the walk entirely (not just from the total), both for
    // consistency with $total_files/$total_dirs above (which already exclude
    // it) and to avoid recursing into what can be a large trash subtree.
    $filtered = new RecursiveCallbackFilterIterator($rdi, function ($current) {
        return $current->getFilename() !== '.recycle';
    });
    $rit = new RecursiveIteratorIterator(
        $filtered,
        RecursiveIteratorIterator::LEAVES_ONLY,
        RecursiveIteratorIterator::CATCH_GET_CHILD
    );
    foreach ($rit as $item) {
        if ($item->isFile()) $total_size += $item->getSize();
    }
    set_cached_total_size($full_path, $total_size);
}
?>
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title data-i18n="titleShared">SMBstack — Shared Folder</title>
    <script src="/i18n.js"></script>
    <link rel="icon" href="data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 100 100'><text y='.9em' font-size='90'>📁</text></svg>" type="image/svg+xml">
    <style>
        :root {
            /* Typography scale */
            --fs-xxs: 0.75rem;
            --fs-xs: 0.8rem;
            --fs-sm: 0.85rem;
            --fs-base: 0.9rem;
            --fs-md: 0.95rem;
            --fs-lg: 1rem;
            --fs-xl: 1.1rem;
            /* Spacing scale */
            --sp-1: 0.25rem;
            --sp-2: 0.5rem;
            --sp-3: 0.75rem;
            --sp-4: 1rem;
            --sp-5: 1.25rem;
            --sp-6: 1.5rem;
            --sp-8: 2rem;
        }

        * { margin: 0; padding: 0; box-sizing: border-box; }

        body {
            font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, Ubuntu, sans-serif;
            background: linear-gradient(135deg, #e2e8f0 0%, #c3cfe2 100%);
            min-height: 100vh;
            transition: background .2s, color .2s;
        }

        .header {
            background: #2c3e50;
            padding: var(--sp-3) var(--sp-4);
            box-shadow: 0 2px 4px rgba(0,0,0,0.1);
            display: flex;
            align-items: center;
            justify-content: space-between;
            flex-wrap: wrap;
            gap: var(--sp-2);
        }

        .header h1 { color: white; font-size: var(--fs-xl); font-weight: 600; display: flex; align-items: center; gap: var(--sp-2); margin: 0 auto; }

        /* ── Dark mode ────────────────────────────────────────────────── */
        body.dark { background: #0f1117; color: #e2e8f0; }
        body.dark .stats-bar,
        body.dark .breadcrumb,
        body.dark .table-container,
        body.dark .upload-area { background: #141721; box-shadow: 0 1px 3px rgba(0,0,0,.4); }
        body.dark .stats-info { color: #90a4ae; }
        body.dark .breadcrumb { color: #78909c; }
        body.dark .breadcrumb a { color: #63b3ed; }
        body.dark .breadcrumb .sep { color: #37474f; }
        body.dark .breadcrumb .current { color: #e2e8f0; }
        body.dark .mkdir-area { background: #1a1d2e; border-bottom-color: #232838; }
        body.dark th { background: #1a1d2e; color: #90a4ae; border-bottom-color: #232838; }
        body.dark td { border-bottom-color: #1a1f2e; color: #cbd5e0; }
        body.dark tr:hover td { background: #1a1d2e; }
        body.dark .name-cell a { color: #e2e8f0; }
        body.dark .name-cell a:hover { color: #63b3ed; }
        body.dark .dir-link { color: #cbd5e0 !important; }
        body.dark .dir-link:hover { color: #fff !important; }
        body.dark .muted { color: #9aabb8; }
        body.dark .no-data { color: #607d8b; }
        body.dark input[type=text], body.dark textarea { background: #0f1117; border-color: #2d3748; color: #e2e8f0; }
        body.dark .alert-success { background: #1a3a1a; color: #9ae6b4; border-color: #276749; }
        body.dark .alert-error   { background: #2d1515; color: #fc8181; border-color: #742a2a; }
        body.dark .alert-warning { background: #2d2500; color: #f6e05e; border-color: #744210; }
        body.dark footer { color: #546e7a; }
        body.dark footer a { color: #546e7a; }
        body.dark footer a:hover { color: #63b3ed; }

        .stats-bar {
            background: white;
            margin: var(--sp-4);
            border-radius: 8px;
            padding: var(--sp-3) var(--sp-4);
            box-shadow: 0 1px 3px rgba(0,0,0,0.1);
            display: flex;
            align-items: center;
            justify-content: space-between;
            flex-wrap: wrap;
            gap: var(--sp-2);
        }

        .stats-info { display: flex; gap: var(--sp-6); flex-wrap: wrap; font-size: var(--fs-sm); color: #475569; }
        .stats-info span { display: flex; align-items: center; gap: var(--sp-1); }

        .toolbar {
            display: flex;
            gap: var(--sp-2);
            flex-wrap: wrap;
        }

        .btn {
            padding: var(--sp-2) var(--sp-3);
            border: none;
            border-radius: 6px;
            cursor: pointer;
            font-size: var(--fs-sm);
            font-weight: 500;
            white-space: nowrap;
            text-decoration: none;
            display: inline-flex;
            align-items: center;
            gap: var(--sp-1);
            transition: background 0.15s;
        }

        .btn-primary   { background: #2563eb; color: white; }
        .btn-primary:hover { background: #1d4ed8; }
        .btn-success   { background: #16a34a; color: white; }
        .btn-success:hover { background: #15803d; }
        .btn-secondary { background: #64748b; color: white; }
        .btn-secondary:hover { background: #475569; }
        .btn-danger    { background: #dc2626; color: white; }
        .btn-danger:hover { background: #b91c1c; }

        .breadcrumb {
            background: white;
            margin: 0 var(--sp-4) var(--sp-4);
            border-radius: 8px;
            padding: var(--sp-2) var(--sp-4);
            box-shadow: 0 1px 3px rgba(0,0,0,0.1);
            font-size: var(--fs-sm);
            display: flex;
            align-items: center;
            gap: var(--sp-1);
            flex-wrap: wrap;
            color: #64748b;
        }

        .breadcrumb a { color: #2563eb; text-decoration: none; }
        .breadcrumb a:hover { text-decoration: underline; }
        .breadcrumb .sep { color: #cbd5e1; }
        .breadcrumb .current { color: #1e293b; font-weight: 500; }

        .alert {
            margin: 0 var(--sp-4) var(--sp-4);
            padding: var(--sp-3) var(--sp-4);
            border-radius: 8px;
            font-size: var(--fs-base);
        }
        .alert-success { background: #dcfce7; color: #166534; border: 1px solid #bbf7d0; }
        .alert-error   { background: #fee2e2; color: #991b1b; border: 1px solid #fecaca; }
        .alert-warning { background: #fef9c3; color: #854d0e; border: 1px solid #fde68a; }

        .mkdir-area {
            display: none;
            padding: var(--sp-3) var(--sp-4);
            background: #f8f9fa;
            border-bottom: 1px solid #dee2e6;
        }
        .mkdir-area.open { display: block; }
        .mkdir-area form { display: flex; align-items: center; gap: var(--sp-3); flex-wrap: wrap; }
        .upload-area {
            background: white;
            margin: 0 var(--sp-4) var(--sp-4);
            border-radius: 8px;
            padding: var(--sp-4);
            box-shadow: 0 1px 3px rgba(0,0,0,0.1);
            display: none;
        }
        .upload-area.open { display: block; }
        .upload-area form { display: flex; align-items: center; gap: var(--sp-3); flex-wrap: wrap; }
        .upload-area input[type=file] { flex: 1; font-size: var(--fs-sm); }

        .table-container {
            background: white;
            border-radius: 12px;
            box-shadow: 0 2px 10px rgba(0,0,0,0.1);
            overflow-x: auto;
            margin: 0 var(--sp-4) var(--sp-4);
        }

        table { width: 100%; border-collapse: collapse; min-width: 600px; }

        th {
            background: #f8fafc;
            text-align: left;
            font-weight: 600;
            color: #475569;
            font-size: var(--fs-sm);
            padding: var(--sp-3) var(--sp-4);
            border-bottom: 1px solid #e2e8f0;
            position: sticky;
            top: 0;
        }

        td { padding: var(--sp-2) var(--sp-4); border-bottom: 1px solid #e2e8f0; font-size: var(--fs-sm); vertical-align: middle; }
        tr:last-child td { border-bottom: none; }
        tr:hover td { background: #f8fafc; }

        .name-cell { display: flex; align-items: center; gap: var(--sp-2); }
        #download-selected:disabled { opacity: .55; cursor: not-allowed; }
        .name-cell a { color: #1e293b; text-decoration: none; }
        .name-cell a:hover { color: #2563eb; }
        .dir-link { color: #374151 !important; font-weight: 500; }
        .dir-link:hover { color: #111827 !important; }

        .muted { color: #47556a; }

        .action-cell { display: flex; gap: var(--sp-2); }

        .no-data { text-align: center; padding: var(--sp-8); color: #64748b; font-size: var(--fs-md); }

        footer { text-align: center; padding: var(--sp-6); font-size: var(--fs-xs); color: #94a3b8; }
        footer a { color: #94a3b8; text-decoration: none; }
        footer a:hover { color: #2563eb; }

        .preview-modal {
            display: none;
            position: fixed;
            inset: 0;
            background: rgba(0,0,0,0.75);
            z-index: 1000;
            align-items: center;
            justify-content: center;
            padding: var(--sp-8);
        }
        .preview-modal.open { display: flex; }
        .preview-modal-inner {
            position: relative;
            max-width: 90vw;
            max-height: 90vh;
            background: white;
            border-radius: 8px;
            padding: var(--sp-4);
        }
        body.dark .preview-modal-inner { background: #141721; }
        .preview-modal-inner img { display: block; max-width: 100%; max-height: 80vh; margin: auto; }
        .preview-modal-inner iframe { width: 80vw; height: 80vh; border: none; }
        .preview-close {
            position: absolute;
            top: -0.6rem;
            right: -0.6rem;
            background: #dc2626;
            color: white;
            border: none;
            border-radius: 50%;
            width: 2rem;
            height: 2rem;
            cursor: pointer;
            font-size: var(--fs-base);
        }

        .upload-area.drag-over { outline: 2px dashed #2563eb; outline-offset: -4px; background: #eff6ff; }
        body.dark .upload-area.drag-over { background: #14213a; }
        .upload-hint { font-size: var(--fs-xxs); color: #94a3b8; margin-top: var(--sp-2); }
        .upload-progress { margin-top: var(--sp-2); height: 8px; background: #e2e8f0; border-radius: 4px; overflow: hidden; display: none; }
        .upload-progress-bar { height: 100%; width: 0%; background: #16a34a; transition: width 0.15s; }
        body.dark .upload-progress { background: #232838; }
    </style>
</head>
<body>

<div class="header" style="display:flex;justify-content:center;">
    <h1>📁 SMBstack &mdash; <span data-i18n="sharedFolder">Shared Folder</span></h1>
</div>

<?php if ($msg === 'success'): ?>
<div class="alert alert-success">✅ <span data-i18n="msgUploaded">File uploaded successfully.</span></div>
<?php elseif ($msg === 'tree_success'): ?>
<div class="alert alert-success">✅ <span data-i18n="msgUploadComplete">Upload complete.</span></div>
<?php elseif ($msg === 'tree_partial'): ?>
<div class="alert alert-warning">⚠️ <span data-i18n="msgTreePartial">Some items could not be uploaded or already exist.</span></div>
<?php elseif ($msg === 'tree_error'): ?>
<div class="alert alert-error">❌ <span data-i18n="msgTreeError">Folder upload failed. Check folder names, permissions and file sizes.</span></div>
<?php elseif ($msg === 'tree_limit'): ?>
<div class="alert alert-error">❌ <span data-i18n="msgTreeLimit">The upload was incomplete. Check the server file count and size limits.</span></div>
<?php elseif (($msg ?? '') === 'partial'): ?>
<div class="alert alert-warning">⚠️ <span data-i18n="msgPartial">Some files were uploaded, but others failed.</span></div>
<?php elseif ($msg === 'recycled'): ?>
<div class="alert alert-success">🗑️ <span data-i18n="msgRecycled">Item moved to recycle bin.</span></div>
<?php elseif ($msg === 'protected'): ?>
<div class="alert alert-error">🔒 <span data-i18n="msgProtected">Root folders cannot be deleted.</span></div>
<?php elseif ($msg === 'root_locked'): ?>
<div class="alert alert-error">🔒 <span data-i18n="msgRootLocked">Not allowed in root: open a folder first.</span></div>
<?php elseif ($msg === 'mkdir_success'): ?>
<div class="alert alert-success">✅ <span data-i18n="msgFolderCreated">Folder created successfully.</span></div>
<?php elseif ($msg === 'mkdir_error'): ?>
<div class="alert alert-error">❌ <span data-i18n="msgFolderFailed">Could not create folder. Check permissions.</span></div>
<?php elseif ($msg === 'newfile_success'): ?>
<div class="alert alert-success">✅ <span data-i18n="msgFileCreated">File created successfully.</span></div>
<?php elseif ($msg === 'newfile_error'): ?>
<div class="alert alert-error">❌ <span data-i18n="msgFileFailed">Could not create file. Check permissions.</span></div>
<?php elseif ($msg === 'exists'): ?>
<div class="alert alert-error">⚠️ <span data-i18n="msgFolderExists">Folder not created: name already in use.</span></div>
<?php elseif ($msg === 'newfile_exists'): ?>
<div class="alert alert-error">⚠️ <span data-i18n="msgFileExists">File not created: name already in use.</span></div>
<?php elseif ($msg === 'upload_exists'): ?>
<div class="alert alert-error">⚠️ <span data-i18n="msgUploadExists">Upload skipped: a file with that name already exists.</span></div>
<?php elseif ($msg === 'csrf_error'): ?>
<div class="alert alert-error">🔄 <span data-i18n="msgCsrf">Security check failed (page may be stale). Please reload the page and try again.</span></div>
<?php elseif ($msg === 'error'): ?>
<div class="alert alert-error">❌ <span data-i18n="msgError">Operation failed. Check permissions.</span></div>
<?php endif; ?>

<div class="stats-bar">
    <div class="stats-info">
        <span>📁 <span data-i18n="folders" data-n="<?= $total_dirs ?>"><?= $total_dirs ?> folder<?= $total_dirs !== 1 ? 's' : '' ?></span></span>
        <span>📎 <span data-i18n="files" data-n="<?= $total_files ?>"><?= $total_files ?> file<?= $total_files !== 1 ? 's' : '' ?></span></span>
        <span>💾 <?= format_size($total_size) ?></span>
    </div>
    <div class="toolbar">
        <button class="btn btn-primary" onclick="location.reload()">🔄 <span data-i18n="reload">Reload</span></button>
        <button class="btn btn-success" onclick="document.getElementById('upload-area').classList.toggle('open');document.getElementById('mkdir-area').classList.remove('open');document.getElementById('newfile-area').classList.remove('open')">⬆️ <span data-i18n="upload">Upload</span></button>
        <button class="btn btn-secondary" onclick="document.getElementById('mkdir-area').classList.toggle('open');document.getElementById('upload-area').classList.remove('open');document.getElementById('newfile-area').classList.remove('open')">📁 <span data-i18n="newFolder">New Folder</span></button>
        <button class="btn btn-secondary" onclick="document.getElementById('newfile-area').classList.toggle('open');document.getElementById('upload-area').classList.remove('open');document.getElementById('mkdir-area').classList.remove('open')">📄 <span data-i18n="newFile">New File</span></button>
        <?php if ($files): ?>
        <button type="button" class="btn btn-success" id="download-selected" onclick="downloadSelectedFiles()" disabled>⬇️ <span data-i18n="downloadSelected">Download Selected</span></button>
        <?php endif; ?>
        <a class="btn btn-secondary" href="/audit/">📊 <span data-i18n="tabAudit">Audit</span></a>
    </div>
</div>

<div class="upload-area" id="upload-area" ondragover="event.preventDefault();this.classList.add('drag-over')" ondragleave="this.classList.remove('drag-over')" ondrop="handleUploadDrop(event)">
    <form method="POST" enctype="multipart/form-data" id="upload-form" onsubmit="return handleUploadSubmit(event)">
        <input type="hidden" name="csrf_token" value="<?= htmlspecialchars($csrf_token) ?>">
        <input type="hidden" name="upload_count" value="0">
        <label class="btn btn-secondary" style="cursor:pointer;margin:0">
            📂 <span data-i18n="selectFilesOrFolder">Select Files or Folder</span>
            <input type="file" name="upload[]" id="upload-input" required multiple style="display:none" onchange="resetUploadTree(this)">
        </label>
        <span id="upload-filenames" style="color:#6c757d;font-size:var(--fs-sm);flex:1"></span>
        <button type="submit" class="btn btn-success" id="btn-send">⬆️ <span data-i18n="send">Send</span></button>
        <button type="button" class="btn btn-secondary" onclick="cancelUpload()">✖️ <span data-i18n="cancel">Cancel</span></button>
    </form>
    <div class="upload-progress" id="upload-progress"><div class="upload-progress-bar" id="upload-progress-bar"></div></div>
    <div class="upload-hint" data-i18n="dropHint">or drag &amp; drop files and folders here</div>
</div>

<div class="mkdir-area" id="mkdir-area">
    <form method="POST">
        <input type="hidden" name="csrf_token" value="<?= htmlspecialchars($csrf_token) ?>">
        <input type="text" name="mkdir" placeholder="Folder name" data-i18n-placeholder="folderName" required style="flex:1;padding:var(--sp-2) var(--sp-3);border-radius:6px;border:1px solid #ced4da;font-size:var(--fs-sm)">
        <button type="submit" class="btn btn-secondary">✔️ <span data-i18n="create">Create</span></button>
        <button type="button" class="btn btn-secondary" onclick="document.getElementById('mkdir-area').classList.remove('open')">✖️ <span data-i18n="cancel">Cancel</span></button>
    </form>
</div>

<div class="mkdir-area" id="newfile-area">
    <form method="POST" style="align-items:flex-start">
        <input type="hidden" name="csrf_token" value="<?= htmlspecialchars($csrf_token) ?>">
        <input type="text" name="newfile" placeholder="File name (e.g. notes.txt)" data-i18n-placeholder="fileName" required style="flex:1;min-width:160px;padding:var(--sp-2) var(--sp-3);border-radius:6px;border:1px solid #ced4da;font-size:var(--fs-sm)">
        <textarea name="newfile_content" placeholder="Optional content..." data-i18n-placeholder="optionalContent" rows="2" style="flex:2;min-width:200px;padding:var(--sp-2) var(--sp-3);border-radius:6px;border:1px solid #ced4da;font-size:var(--fs-sm);font-family:inherit;resize:vertical"></textarea>
        <button type="submit" class="btn btn-secondary">✔️ <span data-i18n="create">Create</span></button>
        <button type="button" class="btn btn-secondary" onclick="document.getElementById('newfile-area').classList.remove('open')">✖️ <span data-i18n="cancel">Cancel</span></button>
    </form>
</div>

<div class="breadcrumb">
    <a href="?path=">📁 <?= htmlspecialchars(basename($base_path)) ?></a>
    <?php
    $crumb_path = '';
    foreach ($parts as $i => $part) {
        $crumb_path .= ($i ? '/' : '') . $part;
        echo '<span class="sep">/</span>';
        if ($i < count($parts) - 1) {
            echo '<a href="?path=' . urlencode($crumb_path) . '">' . htmlspecialchars($part) . '</a>';
        } else {
            echo '<span class="current">' . htmlspecialchars($part) . '</span>';
        }
    }
    ?>
</div>

<div class="table-container">
    <table>
        <thead>
            <tr>
                <th style="width:45%" data-i18n="name">Name</th>
                <th style="width:12%" data-i18n="size">Size</th>
                <th style="width:20%" data-i18n="modified">Modified</th>
                <th style="width:23%" data-i18n="actions">Actions</th>
            </tr>
        </thead>
        <tbody>
        <?php if ($in_subdir):
            $parent = dirname($request) === '.' ? '' : dirname($request); ?>
            <tr>
                <td colspan="4">
                    <div class="name-cell">
                        <span>⬆️</span>
                        <a class="dir-link" href="?path=<?= urlencode($parent) ?>" data-i18n="parentFolder">.. (parent folder)</a>
                    </div>
                </td>
            </tr>
        <?php endif; ?>

        <?php foreach ($dirs as $dir):
            $rel   = ($in_subdir ? $request . '/' : '') . $dir;
            $mtime = filemtime($full_path . '/' . $dir);
        ?>
            <tr>
                <td>
                    <div class="name-cell">
                        <span>📂</span>
                        <a class="dir-link" href="?path=<?= urlencode($rel) ?>"><?= htmlspecialchars($dir) ?></a>
                    </div>
                </td>
                <td class="muted">&mdash;</td>
                <td class="muted"><?= date('Y-m-d H:i', $mtime) ?></td>
                <td><div class="action-cell">
                    <a class="btn btn-primary" href="?path=<?= urlencode($rel) ?>">📂 <span data-i18n="open">Open</span></a>
                    <?php if (substr_count($rel, '/') >= 1): ?>
                    <form method="POST" style="display:inline" onsubmit="return confirm(t('confirmFolder'))">
                        <input type="hidden" name="csrf_token" value="<?= htmlspecialchars($csrf_token) ?>">
                        <input type="hidden" name="recycle" value="<?= htmlspecialchars($rel) ?>">
                        <button type="submit" class="btn btn-danger">🗑️</button>
                    </form>
                    <?php endif; ?>
                </div></td>
            </tr>
        <?php endforeach; ?>

        <?php foreach ($files as $file):
            $file_full = $full_path . '/' . $file;
            $rel       = ($in_subdir ? $request . '/' : '') . $file;
            $size      = filesize($file_full);
            $mtime     = filemtime($file_full);
            $dl_url    = '/shared/files/' . implode('/', array_map('rawurlencode', explode('/', ltrim($rel, '/'))));
            $ext       = strtolower(pathinfo($file, PATHINFO_EXTENSION));
            $is_image  = in_array($ext, ['jpg', 'jpeg', 'png', 'gif', 'webp'], true);
            $is_pdf    = $ext === 'pdf';
        ?>
            <tr>
                <td>
                    <div class="name-cell">
                        <input type="checkbox" class="download-choice" aria-label="Select <?= htmlspecialchars($file) ?> for download" data-i18n-aria="selectFile" data-name="<?= htmlspecialchars($file) ?>" onchange="updateDownloadSelection()">
                        <span><?= get_icon($file) ?></span>
                        <a href="<?= htmlspecialchars($dl_url) ?>" target="_blank"><?= htmlspecialchars($file) ?></a>
                    </div>
                </td>
                <td class="muted"><?= format_size($size) ?></td>
                <td class="muted"><?= date('Y-m-d H:i', $mtime) ?></td>
                <td><div class="action-cell">
                    <?php if ($is_image): ?>
                    <button type="button" class="btn btn-primary" onclick="openPreview('<?= htmlspecialchars($dl_url, ENT_QUOTES) ?>','image')">👁️ <span data-i18n="preview">Preview</span></button>
                    <?php elseif ($is_pdf): ?>
                    <button type="button" class="btn btn-primary" onclick="openPreview('<?= htmlspecialchars($dl_url, ENT_QUOTES) ?>','pdf')">👁️ <span data-i18n="preview">Preview</span></button>
                    <?php else: ?>
                    <a class="btn btn-primary" href="<?= htmlspecialchars($dl_url) ?>" target="_blank">👁️ <span data-i18n="view">View</span></a>
                    <?php endif; ?>
                    <a class="btn btn-success" href="<?= htmlspecialchars($dl_url) ?>" download>⬇️ <span data-i18n="download">Download</span></a>
                    <?php if (substr_count($rel, '/') >= 1): ?>
                    <form method="POST" style="display:inline" onsubmit="return confirm(t('confirmFile'))">
                        <input type="hidden" name="csrf_token" value="<?= htmlspecialchars($csrf_token) ?>">
                        <input type="hidden" name="recycle" value="<?= htmlspecialchars($rel) ?>">
                        <button type="submit" class="btn btn-danger">🗑️</button>
                    </form>
                    <?php endif; ?>
                </div></td>
            </tr>
        <?php endforeach; ?>

        <?php if (empty($dirs) && empty($files)): ?>
            <tr><td colspan="4"><div class="no-data">📭 <span data-i18n="emptyFolder">Empty folder</span></div></td></tr>
        <?php endif; ?>
        </tbody>
    </table>
</div>

<footer>
    <a href="https://github.com/maravento/smbstack" target="_blank">SMBstack</a>
    &mdash; maravento.com
</footer>

<div class="preview-modal" id="preview-modal" onclick="if (event.target === this) closePreview()">
    <div class="preview-modal-inner">
        <button class="preview-close" onclick="closePreview()">✖️</button>
        <div id="preview-content"></div>
    </div>
</div>

<script>
function openPreview(url, type) {
    var content = document.getElementById('preview-content');
    content.innerHTML = '';
    if (type === 'image') {
        var img = document.createElement('img');
        img.src = url;
        content.appendChild(img);
    } else if (type === 'pdf') {
        var frame = document.createElement('iframe');
        frame.src = url;
        content.appendChild(frame);
    }
    document.getElementById('preview-modal').classList.add('open');
}

function closePreview() {
    document.getElementById('preview-modal').classList.remove('open');
    document.getElementById('preview-content').innerHTML = '';
}

document.addEventListener('keydown', function(e) {
    if (e.key === 'Escape') closePreview();
});

function updateDownloadSelection() {
    document.getElementById('download-selected').disabled =
        !document.querySelector('.download-choice:checked');
}

function downloadSelectedFiles() {
    document.querySelectorAll('.download-choice:checked').forEach(function(choice) {
        choice.closest('tr').querySelector('a[download]').click();
    });
}

function updateUploadLabel(input) {
    var n = input.files.length;
    document.getElementById('upload-filenames').textContent = n === 1
        ? '✔️ ' + input.files[0].name.substring(0, 40)
        : n ? '✔️ ' + t('filesSelected', { n: n }) : '';
}

var uploadTree = null;
var readingUploadTree = null;

function resetUploadTree(input) {
    uploadTree = null;
    input.required = true;
    updateUploadLabel(input);
}

function cancelUpload() {
    var input = document.getElementById('upload-input');
    if (readingUploadTree) {
        readingUploadTree = null;
        input.disabled = false;
        document.getElementById('btn-send').disabled = false;
    }
    input.value = '';
    resetUploadTree(input);
    document.getElementById('upload-area').classList.remove('open');
}

async function readUploadDirectory(entry, parent, tree) {
    if (readingUploadTree !== tree) return;
    var path = parent ? parent + '/' + entry.name : entry.name;
    tree.directories.push(path);
    var reader = entry.createReader();
    while (readingUploadTree === tree) {
        var entries = await new Promise(function(resolve, reject) {
            reader.readEntries(resolve, reject);
        });
        if (!entries.length) return;
        for (var child of entries) {
            if (readingUploadTree !== tree) return;
            if (child.isDirectory) {
                await readUploadDirectory(child, path, tree);
            } else if (child.isFile) {
                var file = await new Promise(function(resolve, reject) {
                    child.file(resolve, reject);
                });
                tree.files.push(file);
                tree.parents.push(path);
            }
        }
    }
}

async function handleUploadDrop(e) {
    e.preventDefault();
    e.currentTarget.classList.remove('drag-over');
    var input = document.getElementById('upload-input');
    var btn = document.getElementById('btn-send');
    if (!e.dataTransfer || btn.disabled) return;
    var items = Array.from(e.dataTransfer.items);
    var entries = items.map(function(item) { return item.webkitGetAsEntry?.(); });
    if (!entries.some(function(entry) { return entry?.isDirectory; })) {
        if (e.dataTransfer.files.length) {
            input.files = e.dataTransfer.files;
            resetUploadTree(input);
        }
        return;
    }

    var files = items.map(function(item, index) {
        return entries[index]?.isDirectory ? null : item.getAsFile();
    }).filter(Boolean);
    var tree = { directories: [], parents: [], files: [] };
    readingUploadTree = tree;
    btn.disabled = true;
    input.disabled = true;
    try {
        for (var entry of entries) {
            if (entry?.isDirectory) await readUploadDirectory(entry, '', tree);
        }
        if (readingUploadTree !== tree) return;
        for (var file of files) {
            tree.files.push(file);
            tree.parents.push('');
        }
        input.value = '';
        input.required = false;
        uploadTree = tree;
        document.getElementById('upload-filenames').textContent =
            t('treeSelected', { folders: tree.directories.length, n: tree.files.length });
    } catch (error) {
        if (readingUploadTree === tree) {
            alert(t('dropFailed'));
        }
    } finally {
        if (readingUploadTree === tree) {
            readingUploadTree = null;
            input.disabled = false;
            btn.disabled = false;
        }
    }
}

function handleUploadSubmit(e) {
    e.preventDefault();
    var form = document.getElementById('upload-form');
    var btn = document.getElementById('btn-send');
    var progressWrap = document.getElementById('upload-progress');
    var progressBar = document.getElementById('upload-progress-bar');

    var data = new FormData(form);
    data.set('upload_count', data.getAll('upload[]').length);
    var url = new URL(window.location.href);
    url.searchParams.delete('msg');
    var tree = uploadTree;
    if (tree) {
        data.delete('upload[]');
        data.append('upload_tree', JSON.stringify({ directories: tree.directories, parents: tree.parents }));
        for (var file of tree.files) data.append('upload[]', file);
    }
    var xhr = new XMLHttpRequest();
    xhr.open('POST', url.href, true);
    xhr.upload.onprogress = function(evt) {
        if (evt.lengthComputable) {
            progressBar.style.width = Math.round((evt.loaded / evt.total) * 100) + '%';
        }
    };
    btn.disabled = true;
    btn.textContent = '⏳ ' + t('uploading');
    progressWrap.style.display = 'block';
    progressBar.style.width = '0%';
    function uploadFailed(message) {
        btn.disabled = false;
        btn.textContent = '⬆️ ' + t('send');
        progressWrap.style.display = 'none';
        alert(message);
    }
    xhr.onload = function() {
        if (xhr.status === 413 || (xhr.status === 200
            && (!xhr.responseURL || !new URL(xhr.responseURL).searchParams.has('msg')))) {
            uploadFailed(t('uploadRejected'));
        } else if (xhr.status >= 400) {
            uploadFailed(t('uploadHttp', { status: xhr.status }));
        } else {
            window.location = xhr.responseURL || window.location.href;
        }
    };
    xhr.onerror = function() {
        uploadFailed(t('uploadNetwork'));
    };
    xhr.send(data);
    return false;
}

window.addEventListener('pageshow', function() {
    if (document.getElementById('download-selected')) updateDownloadSelection();
});

function initTheme() {
    var saved = '';
    try { saved = localStorage.getItem('smbstack_theme') || ''; } catch (e) {}
    if (saved === 'dark') document.body.classList.add('dark');
}
initTheme();

window.addEventListener('message', function(e) {
    if (e.origin !== window.location.origin || !e.data || !e.data.smbstackTheme) return;
    document.body.classList.toggle('dark', e.data.smbstackTheme === 'dark');
});
</script>

</body>
</html>
