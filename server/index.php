<?php
declare(strict_types=1);

$private = dirname(__DIR__, 2) . '/assistia-private';
$path = parse_url($_SERVER['REQUEST_URI'], PHP_URL_PATH);
if ($path === '/.well-known/apple-app-site-association' || $path === '/.well-known/assetlinks.json') {
    header('Content-Type: application/json');
    readfile($private . '/' . basename($path));
    exit;
}
if ($path === '/assistia/invite') {
    header('Content-Type: text/plain; charset=utf-8');
    header('Referrer-Policy: no-referrer');
    header('Cache-Control: no-store');
    echo "Invitasjon til Assistia\n\n"
        . "1. Kopier hele invitasjonslenken fra meldingen du fikk. Hold lenken privat.\n"
        . "2. iPhone: Installer TestFlight og be administratoren om tilgang til Assistia. "
        . "Android: Be administratoren om den signerte Assistia-appen. Installer nyeste versjon.\n"
        . "3. Trykk på lenken i meldingen igjen, eller åpne Assistia → Innstillinger → Bruk invitasjon og lim inn lenken.\n"
        . "4. Velg brukernavn og passord. Du kan aktivere biometrisk innlogging på enheten.\n\n"
        . "Lenken kan bare brukes én gang og er gyldig i sju dager.";
    exit;
}
require $private . '/api.php';
