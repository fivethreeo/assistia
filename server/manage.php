<?php
declare(strict_types=1);
if (PHP_SAPI !== 'cli') exit(1);
require __DIR__ . '/db.php';

$db = database();
switch ($argv[1] ?? '') {
case 'invitations':
    $db->exec('CREATE TABLE IF NOT EXISTS assistia_invitations (
        employee VARCHAR(150) PRIMARY KEY, digest CHAR(64) NOT NULL UNIQUE, expires DATETIME NOT NULL
    ) ENGINE=InnoDB CHARACTER SET utf8mb4 COLLATE utf8mb4_bin');
    break;
case 'init':
    $db->exec('CREATE TABLE IF NOT EXISTS assistia_accounts (
        login VARCHAR(100) PRIMARY KEY, password_hash VARCHAR(255) NOT NULL,
        employee VARCHAR(150), is_admin BOOLEAN NOT NULL DEFAULT FALSE
    ) ENGINE=InnoDB CHARACTER SET utf8mb4');
    $db->exec('CREATE TABLE IF NOT EXISTS assistia_sessions (
        digest CHAR(64) PRIMARY KEY, login VARCHAR(100) NOT NULL, expires DATETIME NOT NULL,
        FOREIGN KEY (login) REFERENCES assistia_accounts(login) ON DELETE CASCADE
    ) ENGINE=InnoDB CHARACTER SET utf8mb4');
    $db->exec('CREATE TABLE IF NOT EXISTS assistia_schedule (
        id INT PRIMARY KEY, revision BIGINT NOT NULL, plan MEDIUMTEXT NOT NULL
    ) ENGINE=InnoDB CHARACTER SET utf8mb4');
    $plan = json_decode(stream_get_contents(STDIN), false, 64, JSON_THROW_ON_ERROR);
    if (count($plan->base->days) !== 42 || count($plan->people) !== 6) exit(1);
    $db->prepare('INSERT INTO assistia_schedule VALUES(1,1,?)')
        ->execute([json_encode($plan, JSON_THROW_ON_ERROR)]);
    break;
case 'account':
    $login = $argv[2] ?? '';
    $password = rtrim(stream_get_contents(STDIN), "\r\n");
    $admin = ($argv[3] ?? '') === '--admin';
    $employee = $admin ? null : ($argv[3] ?? '');
    $plan = json_decode($db->query('SELECT plan FROM assistia_schedule WHERE id=1')->fetchColumn());
    if (!preg_match('/^[a-zA-Z0-9._-]{1,100}$/D', $login) || strlen($password) < 12 ||
        strlen($password) > 72 || (!$admin && !in_array($employee, $plan->people, true))) {
        fwrite(STDERR, "Invalid login, password length (12–72 bytes), or employee.\n");
        exit(1);
    }
    $db->beginTransaction();
    $db->prepare('INSERT INTO assistia_accounts VALUES(?,?,?,?)
        ON DUPLICATE KEY UPDATE password_hash=VALUES(password_hash),employee=VALUES(employee),is_admin=VALUES(is_admin)')
        ->execute([$login, password_hash($password, PASSWORD_DEFAULT), $employee, (int)$admin]);
    $db->prepare('DELETE FROM assistia_sessions WHERE login=?')->execute([$login]);
    $db->commit();
    echo "Account saved.\n";
    break;
case 'remove':
    $db->prepare('DELETE FROM assistia_accounts WHERE login=? AND is_admin=0')->execute([$argv[2]]);
    break;
default:
    fwrite(STDERR, "Usage: php manage.php init | account LOGIN (--admin | EMPLOYEE) | remove LOGIN\n");
    exit(1);
}
