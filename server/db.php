<?php
declare(strict_types=1);

function database(): PDO {
    $config = json_decode(file_get_contents(dirname(__DIR__) . '/webeasy-private/current/api/database.json'),
        false, 32, JSON_THROW_ON_ERROR);
    return new PDO($config->dsn, $config->user, $config->password, [
        PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
        PDO::ATTR_EMULATE_PREPARES => false,
        PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_OBJ
    ]);
}
