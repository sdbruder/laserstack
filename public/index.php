<?php

/**
 * The Laser Stack dashboard.
 *
 * Laser Stack serves every project of the projects directory under one suffix,
 * and this checkout is one of those projects, so this page is reached like any
 * other project: the catch-all vhost needs only public/index.php to exist.
 *
 * The page is read-only. It writes nothing, runs no command and prints no
 * credential: it reports the PHP it runs on, the projects the stack serves (each
 * one asked for its front page), the services of the profile that answer, and
 * the versions this checkout supports.
 *
 * A render that arrives with the header X-Laserstack-Probe asks no project: this
 * page is one of the projects, so a probe of itself would render the page again
 * and fan out.
 */

declare(strict_types=1);

$root = dirname(__DIR__);
$projectsDir = (string) (getenv('PROJECTS_DIR') ?: '/var/www');
$suffix = suffix();
$host = (string) ($_SERVER['HTTP_HOST'] ?? '');
$self = basename($root);

// the page reloads itself every this many seconds; ?refresh=0 turns it off.
// every render also asks each servable project for its front page, so the
// default is thirty seconds rather than ten: ?refresh=10 asks for faster
$refreshSeconds = 30;

function e(string $value): string
{
    return htmlspecialchars($value, ENT_QUOTES, 'UTF-8');
}

/**
 * The suffix the stack serves under. The environment of the app container
 * carries it, and the vhost nginx rendered at start-up carries it too, which is
 * the copy that decides the answer. A pool of the newer images clears the
 * environment, so the rendered file is the fallback that always works.
 */
function suffix(): string
{
    $fromEnvironment = trim((string) getenv('SUFFIX'), '.');
    if ($fromEnvironment !== '') {
        return $fromEnvironment;
    }
    $files = [
        '/etc/nginx/laserstack/multiProjectLaravel.conf',
        '/etc/nginx/sites-enabled/multiProjectLaravel.conf',
        '/etc/nginx/http.d/multiProjectLaravel.conf.template',
    ];
    foreach ($files as $file) {
        $config = @file_get_contents($file);
        if ($config !== false && preg_match('/\\.([A-Za-z0-9.\-]+)\$"/', $config, $match) === 1) {
            return $match[1];
        }
    }

    return 'localdev.it';
}

/**
 * The certificate the container serves. HTTPS is a mode of the compose call, so
 * the mount answers for it: config/tls/serve is mounted at /etc/nginx/tls while
 * the mode is on, and the checkout writes `source` beside the certificate. The
 * key is never read: nothing here needs it, and nothing here prints it.
 */
function tlsState(): array
{
    $state = ['on' => false, 'source' => null, 'certificate' => null, 'error' => null];
    $certificate = '/etc/nginx/tls/laserstack.pem';
    if (!is_file($certificate)) {
        return $state;
    }
    $state['on'] = true;
    $source = @file_get_contents('/etc/nginx/tls/source');
    $state['source'] = $source === false ? null : trim((string) $source);
    $pem = @file_get_contents($certificate);
    $parsed = $pem === false ? false : @openssl_x509_parse($pem);
    if ($parsed === false) {
        $state['error'] = $pem === false ? 'the file cannot be read' : 'the certificate cannot be parsed';

        return $state;
    }
    $state['certificate'] = [
        'subject' => (string) ($parsed['subject']['CN'] ?? '(no common name)'),
        'issuer' => (string) ($parsed['issuer']['CN'] ?? '(no common name)'),
        'issuerOrg' => isset($parsed['issuer']['O']) ? (string) $parsed['issuer']['O'] : null,
        'from' => isset($parsed['validFrom_time_t']) ? (int) $parsed['validFrom_time_t'] : null,
        'to' => isset($parsed['validTo_time_t']) ? (int) $parsed['validTo_time_t'] : null,
        'names' => isset($parsed['extensions']['subjectAltName']) ? (string) $parsed['extensions']['subjectAltName'] : null,
    ];

    return $state;
}

/** One TCP connect: the cheapest proof that a service of the profile is up. */
function probe(string $host, int $port, float $timeout = 0.4): array
{
    $start = microtime(true);
    $socket = @fsockopen($host, $port, $errno, $errstr, $timeout);
    $ms = (int) round((microtime(true) - $start) * 1000);
    if ($socket === false) {
        return ['up' => false, 'ms' => null];
    }
    fclose($socket);

    return ['up' => true, 'ms' => $ms];
}

/** The subdirectory names of a config directory, in version order. */
function versions(string $base): array
{
    $found = [];
    foreach (glob($base . '/*', GLOB_ONLYDIR) ?: [] as $dir) {
        $found[] = basename($dir);
    }
    sort($found, SORT_NATURAL);

    return $found;
}

/**
 * The config directory of the running PHP. Alpine names the directory of the
 * 8.0 series config/php8, and 7.4 is config/php74.
 */
function php_config_dir(string $version): string
{
    $parts = explode('.', $version);
    $digits = ($parts[0] ?? '') . ($parts[1] ?? '');
    if ($digits === '80' || $digits === '8') {
        return 'php8';
    }

    return 'php' . $digits;
}

/**
 * The PHP version a project asks for in its `.laserstack`, or null when it asks
 * for none and follows the version of the stack. The file is read, never
 * sourced, and `laser use php 8.5` writes it.
 */
function php_at(string $path): ?string
{
    $file = @file_get_contents($path . '/.laserstack');
    if ($file === false || preg_match('/^PHP_VERSION=(.+)$/m', $file, $matches) !== 1) {
        return null;
    }
    $version = trim($matches[1], " \t\r\n\"'");

    return $version === '' ? null : $version;
}

/**
 * The services a project asks for in the SERVICES line of its `.laserstack`:
 * redis, valkey, mysql, mariadb, postgres, memcached, elasticsearch or a cloud
 * emulator. The file is read, never sourced.
 *
 * @return list<string>
 */
function project_services(string $path): array
{
    $file = @file_get_contents($path . '/.laserstack');
    if ($file === false || preg_match('/^SERVICES=(.*)$/m', $file, $matches) !== 1) {
        return [];
    }
    $names = [];
    foreach (preg_split('/[,\s]+/', trim($matches[1], " \t\r\n\"'")) ?: [] as $name) {
        if ($name !== '') {
            $names[] = $name;
        }
    }

    return $names;
}

/**
 * The OCTANE value of a project's `.laserstack`, or null when it has none.
 * The file is read, never sourced.
 */
function octane_at(string $path): ?string
{
    $file = @file_get_contents($path . '/.laserstack');
    if ($file === false || preg_match('/^OCTANE=(.+)$/m', $file, $matches) !== 1) {
        return null;
    }
    $value = trim($matches[1], " \t\r\n\"'");

    return $value === '' ? null : $value;
}

/**
 * The driver `laser scan` identifies a project by, in the order of
 * `drivers::config`, which is the order that decides, and with the markers of
 * libs/*Driver.sh. A project of no driver gets no vhost of its own; the
 * multi-project vhost serves it when it has a public/index.php.
 */
function driver(string $path): ?string
{
    if (is_file($path . '/laserstack-nginx.conf')) {
        return 'generic';
    }
    if (is_file($path . '/Cargo.toml')
        && preg_match('/(^\s*laravel-rust\s*[.=]|package\s*=\s*"laravel-rust")/m', (string) @file_get_contents($path . '/Cargo.toml')) === 1) {
        return 'laravel-rust';
    }
    if (is_file($path . '/go.mod')
        && preg_match('/(^|\s)go\.laravel\.com(\s|$)/m', (string) @file_get_contents($path . '/go.mod')) === 1) {
        return 'laravel-go';
    }
    if (is_file($path . '/wp-config.php') || is_file($path . '/wp-config-sample.php')) {
        return 'wordpress';
    }
    if (is_file($path . '/artisan') && is_file($path . '/public/index.php')) {
        $octaneVersion = php_at($path) ?? ((string) getenv('PHP_VERSION') ?: PHP_VERSION);
        if (octane_at($path) === 'frankenphp' && in_array($octaneVersion, ['8.2', '8.3', '8.4', '8.5', '8.6'], true)) {
            return 'octane';
        }

        return 'laravel';
    }
    if (is_file($path . '/symfony.lock') && is_file($path . '/public/index.php')) {
        return 'symfony';
    }

    return null;
}

/**
 * The active profiles: the PROFILES of .env, or the one the container carries,
 * plus the PHP worker and the SERVICES every project declares in its
 * `.laserstack`. Returns null when no source can be read: a service of an
 * enabled profile that does not answer is a fault, a service of a profile that
 * is off is simply not running.
 *
 * @return list<string>|null
 */
function enabledProfiles(string $envFile, string $projectsDir, string $phpVersion): ?array
{
    $file = @file_get_contents($envFile);
    if ($file !== false) {
        $raw = preg_match('/^PROFILES=(.*)$/m', $file, $match) === 1 ? $match[1] : '';
    } else {
        $raw = getenv('PROFILES');
        if ($raw === false) {
            return null;
        }
    }
    $names = [];
    $add = static function (string $name) use (&$names): void {
        $name = trim($name);
        if ($name !== '' && !in_array($name, $names, true)) {
            $names[] = $name;
        }
    };
    foreach (explode(',', trim($raw, " \t\r\n\"'")) as $name) {
        $add($name);
    }
    foreach (scandir($projectsDir) ?: [] as $entry) {
        if ($entry === '.' || $entry === '..' || $entry[0] === '.' || !is_dir($projectsDir . '/' . $entry)) {
            continue;
        }
        $path = $projectsDir . '/' . $entry;
        $php = php_at($path);
        if ($php !== null && $php !== $phpVersion) {
            $add('php' . str_replace('.', '', $php));
        }
        foreach (project_services($path) as $name) {
            $add($name);
        }
    }

    return $names;
}

/**
 * The key of a curl handle: an object from PHP 8.0 and a resource before that,
 * and this page runs on every series of the image.
 */
function handle_key($handle): int
{
    return is_object($handle) ? spl_object_id($handle) : (int) $handle;
}

/**
 * The answer of the front page of each project: one HEAD request per project
 * through the vhost of that name. The container resolves no *.SUFFIX name (the
 * resolver of the suffix lives on the host), so the request goes to the nginx
 * of this very container on 127.0.0.1 and the Host header picks the vhost. A
 * project that answers nothing within the timeout reads as no answer.
 *
 * @return array<string, int|null> the status code per project name, null when
 *                                 nothing answered
 */
function project_statuses(array $names, string $suffix, float $timeout = 0.8): array
{
    if ($names === [] || !extension_loaded('curl')) {
        return [];
    }
    $multi = curl_multi_init();
    $byHandle = [];
    foreach ($names as $name) {
        $handle = curl_init('http://127.0.0.1/');
        if ($handle === false) {
            continue;
        }
        curl_setopt_array($handle, [
            CURLOPT_NOBODY => true,
            CURLOPT_HTTPHEADER => ['Host: ' . $name . '.' . $suffix, 'X-Laserstack-Probe: 1'],
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_FOLLOWLOCATION => false,
            CURLOPT_CONNECTTIMEOUT_MS => 300,
            CURLOPT_TIMEOUT_MS => (int) round($timeout * 1000),
        ]);
        curl_multi_add_handle($multi, $handle);
        $byHandle[handle_key($handle)] = [$name, $handle];
    }
    do {
        $state = curl_multi_exec($multi, $running);
        if ($running > 0) {
            curl_multi_select($multi, $timeout);
        }
    } while ($running > 0 && $state === CURLM_OK);

    $statuses = [];
    while (($info = curl_multi_info_read($multi)) !== false) {
        $handle = $info['handle'];
        [$name] = $byHandle[handle_key($handle)] ?? [null, null];
        $code = (int) curl_getinfo($handle, CURLINFO_RESPONSE_CODE);
        if ($name !== null) {
            $statuses[$name] = $code > 0 ? $code : null;
        }
        curl_multi_remove_handle($multi, $handle);
    }
    curl_multi_close($multi);

    return $statuses;
}

$services = [
    ['label' => 'MySQL', 'host' => 'mysql', 'port' => 3306, 'profile' => 'mysql'],
    ['label' => 'MariaDB', 'host' => 'mariadb', 'port' => 3306, 'profile' => 'mariadb'],
    ['label' => 'PostgreSQL', 'host' => 'postgres', 'port' => 5432, 'profile' => 'postgres'],
    ['label' => 'redis', 'host' => 'redis', 'port' => 6379, 'profile' => 'redis'],
    ['label' => 'valkey', 'host' => 'valkey', 'port' => 6379, 'profile' => 'valkey'],
    ['label' => 'memcached', 'host' => 'memcached', 'port' => 11211, 'profile' => 'memcached'],
    ['label' => 'Elasticsearch', 'host' => 'elasticsearch', 'port' => 9200, 'profile' => 'elasticsearch'],
    // the cloud emulators: the name on the network is the name of the profile,
    // and a socket to the port of the emulator answers as soon as it listens
    ['label' => 's3 (RustFS)', 'host' => 's3', 'port' => 9000, 'profile' => 's3'],
    ['label' => 'gcs (fake-gcs-server)', 'host' => 'gcs', 'port' => 4443, 'profile' => 'gcs'],
    ['label' => 'azure (Azurite)', 'host' => 'azure', 'port' => 10000, 'profile' => 'azure'],
    ['label' => 'aws (Floci)', 'host' => 'aws', 'port' => 4566, 'profile' => 'aws'],
];

// The server version of the profile, when one answers. The credentials come
// from the environment of the app container and are never printed.
$serverVersion = null;
$clientVersion = null;
$serverError = null;
if (extension_loaded('pdo_mysql')) {
    $candidates = [
        ['MYSQL_USER', 'MYSQL_PASSWORD', 'MYSQL_DATABASE'],
        ['MARIADB_USER', 'MARIADB_PASSWORD', 'MARIADB_DATABASE'],
    ];
    foreach ($candidates as [$userVar, $passVar, $nameVar]) {
        $user = getenv($userVar);
        if ($user === false || $user === '') {
            continue;
        }
        try {
            $dsn = 'mysql:host=db;port=3306;dbname=' . (getenv($nameVar) ?: 'mysql');
            $pdo = new PDO($dsn, $user, (string) getenv($passVar), [
                PDO::ATTR_TIMEOUT => 2,
                PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
            ]);
            $serverVersion = (string) $pdo->query('select version()')->fetchColumn();
            $clientVersion = (string) $pdo->getAttribute(PDO::ATTR_CLIENT_VERSION);
            break;
        } catch (Throwable $error) {
            $serverError = $error->getMessage();
        }
    }
}

$projects = [];
foreach (scandir($projectsDir) ?: [] as $entry) {
    if ($entry === '.' || $entry === '..' || $entry[0] === '.') {
        continue;
    }
    $path = $projectsDir . '/' . $entry;
    if (!is_dir($path)) {
        continue;
    }
    $projects[] = [
        'name' => $entry,
        'index' => is_file($path . '/public/index.php'),
        'public' => is_dir($path . '/public'),
        // the scan of the container renders into sites-enabled, the one on the
        // host into the mounted http.d
        'vhost' => is_file('/etc/nginx/http.d/' . $entry . '.conf')
            || is_file('/etc/nginx/sites-enabled/' . $entry . '.conf'),
        'driver' => driver($path),
        'php' => php_at($path),
        'services' => project_services($path),
        'self' => $entry === $self,
    ];
}
$profiles = enabledProfiles($root . '/.env', $projectsDir, PHP_VERSION);

// only a project the stack can serve is asked for its front page: one with a
// vhost of its own, or one the multi-project vhost reaches through public/
$probed = array_values(array_map(
    static fn (array $project): string => $project['name'],
    array_filter($projects, static fn (array $project): bool => $project['vhost'] || $project['index'])
));
// this page is one of the projects, so a probe of it would render the page
// again and fan out: the probe carries a header, and a render that sees that
// header asks nobody
$statuses = ($_SERVER['HTTP_X_LASERSTACK_PROBE'] ?? '') === '1'
    ? []
    : project_statuses($probed, $suffix);

$phpVersion = PHP_VERSION;
$phpDir = php_config_dir($phpVersion);
$phpSeries = array_values(array_filter(
    versions($root . '/config'),
    // a version directory is php<digits>: config/php-fpm-worker is the pool of
    // the workers and not a version, so it stays out of this card
    static fn (string $name): bool => preg_match('/^php[0-9]+$/', $name) === 1
));
$engines = [];
foreach (['mysql', 'mariadb', 'postgres', 'redis', 'valkey', 'elasticsearch'] as $engine) {
    $engines[$engine] = versions($root . '/config/' . $engine);
}

$extensions = [
    'pdo_mysql', 'pdo_pgsql', 'mysqli', 'sqlite3', 'redis', 'memcached', 'mongodb',
    'opcache', 'xdebug', 'gd', 'imagick', 'intl', 'zip', 'bcmath', 'sodium', 'pcntl',
];

$changelog = @file($root . '/CHANGELOG.md', FILE_IGNORE_NEW_LINES) ?: [];
$changelogHead = array_slice($changelog, 0, 24);
?><!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Laser Stack</title>
<style>
:root { --fg:#1b1f23; --muted:#6a737d; --dim:#57606a; --bg:#f6f7f9; --card:#fff; --line:#e1e4e8; --pill-line:#9aa4ae; --ok:#1a7f37; --off:#b42318; --accent:#6f42c1; }
@media (prefers-color-scheme: dark) { :root { --fg:#e6edf3; --muted:#8b949e; --dim:#b9c2cc; --bg:#0d1117; --card:#161b22; --line:#30363d; --pill-line:#57626d; --ok:#3fb950; --off:#f85149; --accent:#a371f7; } }
* { box-sizing:border-box; }
body { margin:0; background:var(--bg); color:var(--fg); font:15px/1.55 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,Helvetica,Arial,sans-serif; }
main { width:100%; padding:20px clamp(16px,2.5vw,44px) 56px; }
header { display:flex; flex-wrap:wrap; align-items:baseline; justify-content:space-between; gap:6px 24px; }
h1 { font-size:30px; margin:0; letter-spacing:-.02em; }
h2 { font-size:14px; text-transform:uppercase; letter-spacing:.08em; color:var(--muted); margin:0 0 12px; }
p.lead { color:var(--muted); margin:8px 0 0; }
.grid { display:grid; grid-template-columns:1fr; gap:14px; margin-top:18px; }
@media (min-width:900px) { .grid { grid-template-columns:repeat(3,1fr); } }
@media (min-width:1500px) { .grid { grid-template-columns:repeat(6,1fr); } }
.card { background:var(--card); border:1px solid var(--line); border-radius:10px; padding:14px 16px; }
.card.wide { grid-column:1/-1; }
.card.wide2 { grid-column:span 2; }
@media (max-width:899px) { .card.wide2 { grid-column:auto; } }
.up, .down { white-space:nowrap; }
td code { overflow-wrap:anywhere; }
table { width:100%; border-collapse:collapse; }
td, th { text-align:left; padding:5px 0; border-bottom:1px solid var(--line); font-size:14px; vertical-align:top; }
td:first-child { white-space:nowrap; padding-right:16px; color:var(--muted); }
tr:last-child td { border-bottom:0; }
code, pre { font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace; font-size:13px; }
pre { background:transparent; margin:0; white-space:pre-wrap; color:var(--muted); }
a { color:var(--accent); text-decoration:none; }
a:hover { text-decoration:underline; }
.up { color:var(--ok); }
.down { color:var(--off); }
.chips { display:flex; flex-wrap:wrap; gap:6px; }
.chip { border:1px solid var(--line); border-radius:999px; padding:2px 10px; font-size:13px; }
.chip.on { border-color:var(--ok); color:var(--ok); }
.chip.off { color:var(--muted); opacity:.65; }
.muted { color:var(--muted); }
.note { color:var(--muted); font-size:13px; margin:10px 0 0; }
ul.projects { list-style:none; margin:0; padding:0; display:grid; grid-template-columns:repeat(auto-fill,minmax(11.5rem,1fr)); gap:6px; }
/* six columns is the widest a tile stays one line for a long project name;
   auto-fill would add a seventh at 1434px and keep going, so the count stops
   here, where it already stands at six */
@media (min-width:1420px) { ul.projects { grid-template-columns:repeat(6,1fr); } }
ul.projects li { display:flex; flex-wrap:wrap; align-items:baseline; gap:4px 6px; padding:4px 9px; border:1px solid var(--line); border-radius:8px; font-size:14px; min-width:0; }
ul.projects li a { flex:1 1 auto; min-width:0; overflow:hidden; text-overflow:ellipsis; white-space:nowrap; }
.pill { flex:0 0 auto; border:1px solid var(--pill-line); border-radius:999px; padding:1px 8px; font-size:11px; letter-spacing:.02em; white-space:nowrap; }
.pill.on { color:var(--ok); border-color:var(--ok); }
.pill.bad { color:var(--off); border-color:var(--off); }
.pill.dim { color:var(--dim); }
footer { margin-top:26px; color:var(--muted); font-size:13px; }
</style>
</head>
<body>
<main>
    <header>
        <h1>Laser Stack</h1>
        <p class="lead">
            Served from <code><?= e($host !== '' ? $host : $self . '.' . $suffix) ?></code>
            by the container of the stack, one of the projects it serves.
        </p>
    </header>

    <div class="grid">
        <section class="card">
            <h2>This container</h2>
            <table>
                <tr><td>PHP</td><td><strong><?= e($phpVersion) ?></strong></td></tr>
                <tr><td>Config directory</td><td><code>config/<?= e($phpDir) ?></code><?= in_array($phpDir, $phpSeries, true) ? '' : ' <span class="muted">(not in the checkout)</span>' ?></td></tr>
                <tr><td>SAPI</td><td><?= e(PHP_SAPI) ?></td></tr>
                <tr><td>Suffix</td><td><code><?= e($suffix) ?></code></td></tr>
            </table>
            <p class="note">The PHP series is the image tag <code>PHP_VERSION</code>: edit <code>.env</code> and run <code>laser up -d</code> to change it. A project can ask for another version in <code>.laserstack</code>, which <code>laser use php 8.5</code> writes: the stack then runs one php-fpm container per version in use.</p>
        </section>

        <section class="card wide2">
            <h2>Services</h2>
            <table>
                <?php foreach ($services as $service): ?>
                    <?php
                    $state = probe($service['host'], $service['port']);
                    $up = $state['up'];
                    // the checkout and the project declarations say whether it
                    // should be running at all
                    $expected = $profiles === null || in_array($service['profile'], $profiles, true);
                    ?>
                    <tr>
                        <td><?= e($service['label']) ?></td>
                        <td><code><?= e($service['host'] . ':' . $service['port']) ?></code></td>
                        <td>
                            <?php if ($up): ?>
                                <span class="up">up</span> <span class="muted"><?= e((string) $state['ms']) ?> ms</span>
                            <?php elseif ($expected): ?>
                                <span class="down">no answer</span>
                            <?php else: ?>
                                <span class="muted">not running</span>
                            <?php endif; ?>
                        </td>
                    </tr>
                <?php endforeach; ?>
            </table>
            <p class="note">A service of an active profile that does not answer reads <span class="down">no answer</span>; a service whose profile is off reads <span class="muted">not running</span>. A project adds its services in <code>.laserstack</code> (<code>SERVICES=redis,mysql</code>), and <code>laser up</code> starts them. MySQL and MariaDB can run together: <code>db</code> names the default engine, the other answers to <code>mysql</code> or <code>mariadb</code>.</p>
        </section>

        <section class="card">
            <h2>Database</h2>
            <?php if ($serverVersion !== null): ?>
                <table>
                    <tr><td>Server</td><td><strong><?= e($serverVersion) ?></strong></td></tr>
                    <tr><td>Client</td><td><code><?= e($clientVersion ?? 'pdo_mysql') ?></code></td></tr>
                </table>
            <?php elseif ($profiles === null || in_array('mysql', $profiles, true) || in_array('mariadb', $profiles, true)): ?>
                <p class="down">The profile is enabled and the server does not answer.</p>
                <p class="note"><?= e($serverError ?? 'laser up -d, and check the log of the container') ?></p>
            <?php else: ?>
                <p class="muted">No SQL engine is running: neither <code>mysql</code> nor <code>mariadb</code> is in <code>PROFILES</code>.</p>
                <p class="note">That is expected with the profile this stack has. Add <code>mysql</code> or <code>mariadb</code> to <code>PROFILES</code> in <code>.env</code> or <code>SERVICES</code> in the project <code>.laserstack</code>, then <code>laser up -d</code>.</p>
            <?php endif; ?>
        </section>

        <section class="card">
            <h2>HTTPS</h2>
            <?php $tls = tlsState(); ?>
            <?php if (!$tls['on']): ?>
                <p class="muted">Off: the container serves http only.</p>
                <p class="note">Turn it on with <code>HTTPS=on</code> in <code>.env</code>, then <code>laser tls</code> and <code>laser up -d</code>.</p>
            <?php elseif ($tls['certificate'] === null): ?>
                <p class="down">On, and the certificate is not usable: <?= e($tls['error'] ?? 'unknown') ?></p>
                <p class="note">Run <code>laser tls</code>, then reload the container.</p>
            <?php else: ?>
                <?php
                $cert = $tls['certificate'];
                $left = $cert['to'] === null ? null : (int) floor(($cert['to'] - time()) / 86400);
                $issuer = $cert['issuerOrg'] === null ? $cert['issuer'] : $cert['issuerOrg'] . ' ' . $cert['issuer'];
                ?>
                <table>
                    <tr><td>Certificate</td><td><strong><?= e($cert['subject']) ?></strong> <span class="muted">by <?= e($issuer) ?></span></td></tr>
                    <?php if ($cert['names'] !== null): ?><tr><td>Names</td><td><code><?= e($cert['names']) ?></code></td></tr><?php endif; ?>
                    <tr><td>Valid</td><td><?= e(gmdate('Y-m-d', (int) $cert['from'])) ?> → <?= e(gmdate('Y-m-d', (int) $cert['to'])) ?><?php if ($left !== null): ?> <span class="<?= $left < 30 ? 'down' : 'muted' ?>"><?= $left < 0 ? 'expired' : '(' . (int) $left . ' days)' ?></span><?php endif; ?></td></tr>
                    <tr><td>Source</td><td><?= $tls['source'] === 'global' ? 'the published certificate' : 'the certificate authority of this machine' ?></td></tr>
                </table>
                <p class="note">443 is published and nginx serves this certificate. <code>laser tls</code> refreshes the copy; <code>laser tls --global</code> forces the published one.</p>
            <?php endif; ?>
        </section>

        <section class="card wide2">
            <h2>Version directories</h2>
            <table>
                <tr><td>PHP</td><td><code><?= e(implode(', ', $phpSeries)) ?></code></td></tr>
                <?php foreach ($engines as $engine => $list): ?>
                    <tr><td><?= e($engine) ?></td><td><code><?= e($list === [] ? 'image only' : implode(', ', $list)) ?></code></td></tr>
                <?php endforeach; ?>
                <tr><td>memcached</td><td><code>image only</code></td></tr>
                <tr><td>s3, gcs, azure, aws</td><td><code>image only</code>, the settings are in <code>docker-compose.yml</code></td></tr>
            </table>
            <p class="note">Each name is a directory under <code>config/</code> and a version the stack can select by environment variable.</p>
        </section>

        <section class="card wide">
            <h2>PHP extensions</h2>
            <div class="chips">
                <?php foreach ($extensions as $extension): ?>
                    <span class="chip <?= extension_loaded($extension) ? 'on' : 'off' ?>"><?= e($extension) ?></span>
                <?php endforeach; ?>
            </div>
        </section>

        <section class="card wide">
            <h2>Projects served</h2>
            <ul class="projects">
                <?php foreach ($projects as $project): ?>
                    <li>
                        <a href="<?= e('//' . $project['name'] . '.' . $suffix . '/') ?>" target="_blank" rel="noopener noreferrer" title="<?= e($project['name'] . '.' . $suffix) ?>"><?= e($project['name']) ?></a>
                        <?php if ($project['driver'] !== null): ?><span class="pill on" title="laser scan writes the vhost of this project with the <?= e($project['driver']) ?> driver"><?= e($project['driver']) ?></span><?php endif; ?>
                        <?php // a project that asks for another PHP version than the container of the stack: the vhost of its own sends its .php requests to the worker of that version ?>
                        <?php if ($project['php'] !== null && $project['php'] !== $phpVersion): ?><span class="pill on" title=".laserstack asks for PHP <?= e($project['php']) ?>: the .php requests of this project are served by the worker container of that version">php <?= e($project['php']) ?></span><?php endif; ?>
                        <?php foreach ($project['services'] as $serviceName): ?><span class="pill on" title=".laserstack asks for the <?= e($serviceName) ?> service"><?= e($serviceName) ?></span><?php endforeach; ?>
                        <?php $code = $statuses[$project['name']] ?? null; ?>
                        <?php if (in_array($project['name'], $probed, true)): ?>
                            <?php if ($code === null): ?><span class="pill dim" title="the front page answered nothing within a second">no answer</span><?php elseif ($code < 400): ?><span class="pill on" title="the front page answers <?= $code ?>"><?= $code ?></span><?php else: ?><span class="pill bad" title="the front page answers <?= $code ?>"><?= $code ?></span><?php endif; ?>
                        <?php endif; ?>
                        <?php if ($project['self']): ?><span class="pill dim">this page</span><?php endif; ?>
                        <?php // the flags of a project the driver does not already describe: no public directory under no driver, and a vhost written outside the driver ?>
                        <?php if ($project['driver'] === null && !$project['public']): ?><span class="pill dim" title="no public directory and no driver: the multi-project vhost cannot serve it">no public/</span><?php endif; ?>
                        <?php if ($project['vhost'] && !in_array($project['driver'], ['wordpress', 'generic', 'laravel-rust', 'laravel-go', 'octane'], true)): ?><span class="pill on" title="laserstack serves this project through an nginx vhost of its own, not through the multi-project one">own vhost</span><?php endif; ?>
                    </li>
                <?php endforeach; ?>
            </ul>
            <p class="note"><code><?= e($projectsDir) ?></code>, <code>PROJECTS_DIRECTORY</code> in <code>.env</code>. A Laravel or Symfony project needs no vhost of its own: add a directory with a <code>public/index.php</code> and it answers on its own name. A <code>.laserstack</code> file adds <code>PHP_VERSION</code> and <code>SERVICES</code> (<code>redis,mysql</code>) to the active profiles, which <code>laser up</code> starts. The scan at every nginx start, and <code>laser scan</code> while the stack is up, writes a vhost of its own for a project that needs one — it ships a <code>laserstack-nginx.conf</code>, it is WordPress, it is Laravel Rust, it is a Laravel Octane project on PHP 8.2 to 8.6, or it asks for another PHP version in <code>.laserstack</code>. The first pill is the driver the scan finds: <code>laravel</code> carries an <code>artisan</code>, <code>symfony</code> a <code>symfony.lock</code>, <code>wordpress</code> a <code>wp-config.php</code>, <code>laravel-rust</code> a <code>Cargo.toml</code> that depends on it, <code>laravel-go</code> a <code>go.mod</code> that requires it, <code>generic</code> a <code>laserstack-nginx.conf</code>, and a project of no driver is served by the multi-project vhost. The code is the answer of the front page, one HEAD request through the vhost of that name: green from 200 to 399, red from 400 up, grey when nothing answered within a second. <code>own vhost</code> means laserstack serves the project through an nginx vhost of its own instead of the multi-project one; <code>no public/</code> means no driver claims it and the multi-project vhost cannot reach it.</p>
        </section>

        <section class="card wide">
            <h2>What is new</h2>
            <pre><?= e(implode("\n", $changelogHead)) ?></pre>
        </section>
    </div>

    <footer>
        <a href="https://localdev.it/laserstack/" target="_blank" rel="noopener noreferrer">Documentation</a> &middot;
        <a href="https://github.com/sdbruder/laserstack" target="_blank" rel="noopener noreferrer">Repository</a> &middot;
        <a href="https://localdev.it/laserstack/compare.html" target="_blank" rel="noopener noreferrer">Comparison</a>
        <p class="note">Running from <code><?= e($root) ?></code>. Read-only status page: it reads the checkout, opens a socket to each service and asks each project for its front page. It reloads itself every <span id="refresh-every">few</span> seconds, keeping your place on the page; append <code>?refresh=0</code> to stop that.</p>
    </footer>
</main>
<script>
  (function () {
    var seconds = Number(new URLSearchParams(location.search).get('refresh') || <?= (int) $refreshSeconds ?>);
    var label = document.getElementById('refresh-every');
    if (label) { label.textContent = seconds ? String(seconds) : '0'; }
    if (!seconds || seconds < 2) { return; }
    var key = 'laserstack-dashboard-scroll';
    var saved = sessionStorage.getItem(key);
    if (saved !== null) { window.scrollTo(0, Number(saved)); sessionStorage.removeItem(key); }
    setInterval(function () {
      if (document.hidden) { return; }
      sessionStorage.setItem(key, String(window.scrollY));
      location.reload();
    }, seconds * 1000);
  })();
</script>
</body>
</html>
