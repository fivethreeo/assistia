<?php
declare(strict_types=1);
require __DIR__ . '/api.php';

$db = new PDO('sqlite::memory:');
$db->exec('CREATE TABLE assistia_accounts (login TEXT PRIMARY KEY, password_hash TEXT);
    CREATE TABLE assistia_sessions (digest TEXT PRIMARY KEY, login TEXT);
    INSERT INTO assistia_sessions VALUES ("current","user"), ("old","user"), ("other","someone");');
$input = (object)['password' => bin2hex(random_bytes(12)), 'newPassword' => bin2hex(random_bytes(12))];
$account = (object)['login' => 'user', 'password_hash' => password_hash($input->password, PASSWORD_DEFAULT)];
$db->prepare('INSERT INTO assistia_accounts VALUES (?,?)')->execute([$account->login, $account->password_hash]);
changePassword($db, $account, 'current', $input);
$saved = $db->query('SELECT password_hash FROM assistia_accounts')->fetchColumn();
$sessions = $db->query('SELECT digest FROM assistia_sessions ORDER BY digest')->fetchAll(PDO::FETCH_COLUMN);
if (!password_verify($input->newPassword, $saved) || password_verify($input->password, $saved)
    || $sessions !== ['current', 'other']) throw new RuntimeException('Password change failed.');
echo "Password change passed.\n";
