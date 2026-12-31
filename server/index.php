<?php
declare(strict_types=1);

$private = dirname(__DIR__, 2) . '/assistia-private';
$path = parse_url($_SERVER['REQUEST_URI'], PHP_URL_PATH);
if ($path === '/.well-known/apple-app-site-association' || $path === '/.well-known/assetlinks.json') {
    header('Content-Type: application/json');
    readfile($private . '/' . basename($path));
    exit;
}
if ($_SERVER['REQUEST_METHOD'] === 'GET') {
    header('Vary: Accept');
    header('X-Content-Type-Options: nosniff');
    header('Referrer-Policy: no-referrer');
    header('Cache-Control: no-store');
    $asset = $_GET['asset'] ?? '';
    $assets = ['app.css' => 'text/css', 'app.js' => 'text/javascript'];
    if (is_string($asset) && isset($assets[$asset])) {
        header("Content-Type: {$assets[$asset]}; charset=utf-8");
        readfile("$private/$asset");
        exit;
    }
    if ($path === '/assistia/invite' || str_contains($_SERVER['HTTP_ACCEPT'] ?? '', 'text/html')) {
        header("Content-Security-Policy: default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'");
        header('Content-Type: text/html; charset=utf-8');
        readfile("$private/app.html");
        exit;
    }
}
require $private . '/api.php';
