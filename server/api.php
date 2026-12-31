<?php
declare(strict_types=1);
require __DIR__ . '/db.php';
require __DIR__ . '/invitations.php';
require __DIR__ . '/schedule.php';
require __DIR__ . '/swaps.php';
ini_set('display_errors', '0');
header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');
header('X-Content-Type-Options: nosniff');

function respond(int $code, array $data): never {
    if (PHP_SAPI === 'cli') throw new RuntimeException($data['error'] ?? 'API error', $code);
    http_response_code($code);
    echo json_encode($data, JSON_THROW_ON_ERROR);
    exit;
}

function check(bool $ok): void {
    if (!$ok) respond(422, ['error' => 'Ugyldig turnus eller endring.']);
}

function validDay($day): bool {
    return is_int($day) && abs($day) <= 365000;
}

function validTimes(object $item): bool {
    return is_int($item->start ?? null) && is_int($item->end ?? null)
        && min($item->start, $item->end) >= 0 && max($item->start, $item->end) < 1440
        && $item->start !== $item->end;
}

function validateShifts($shifts, object $plan): void {
    check(is_array($shifts) && count($shifts) <= 100);
    $ids = [];
    foreach ($shifts as $shift) {
        check(is_object($shift) && is_string($shift->id ?? null)
            && preg_match('/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/iD', $shift->id)
            && (!isset($shift->splitFrom) || (is_string($shift->splitFrom)
                && preg_match('/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/iD', $shift->splitFrom)))
            && !isset($ids[$shift->id]) && in_array($shift->code ?? null, array_column($plan->types, 'code'), true)
            && (!isset($shift->person) || in_array($shift->person, $plan->people, true))
            && is_bool($shift->nextDay ?? null)
            && validTimes($shift));
        $ids[$shift->id] = true;
    }
}

function validatePlan($plan): void {
    check(is_object($plan) && is_array($plan->people ?? null) && is_array($plan->types ?? null)
        && count($plan->types) > 0 && is_array($plan->requests ?? null)
        && is_array($plan->scheduled ?? null) && is_array($plan->drafts ?? null)
        && is_object($plan->exceptions ?? null) && is_object($plan->internalDays ?? null));
    foreach ($plan->people as $name) check(is_string($name) && trim($name) !== '');
    foreach ($plan->types as $type) {
        check(is_string($type->code ?? null) && is_string($type->name ?? null) && is_bool($type->night ?? null)
            && validTimes($type));
    }
    foreach ([$plan->base, ...$plan->scheduled, ...$plan->drafts] as $rotation) {
        check(is_array($rotation->days ?? null) && count($rotation->days) >= 7
            && count($rotation->days) <= 364 && count($rotation->days) % 7 === 0
            && validDay($rotation->start ?? null) && is_string($rotation->name ?? null));
        foreach ($rotation->days as $shifts) validateShifts($shifts, $plan);
    }
    foreach ([$plan->exceptions, $plan->internalDays] as $days) {
        foreach ($days as $day => $shifts) {
            check((string)(int)$day === (string)$day && validDay((int)$day));
            validateShifts($shifts, $plan);
        }
    }
}

function proposal(object $input, object $plan, object $account): void {
    $request = $input->request ?? null;
    check(is_object($request) && is_object($request->after ?? null) && count((array)$request->after) > 0
        && count((array)$request->after) <= 42 && is_string($request->note ?? null)
        && strlen($request->note) <= 2000 && is_string($request->id ?? null)
        && preg_match('/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/iD', $request->id));
    $revision = ($input->action ?? '') === 'revise';
    $direct = ($input->action ?? '') === 'internal';
    if (($direct || $revision) && !$account->is_admin) respond(403, ['error' => 'Kun administrator.']);
    $author = $direct ? $account->login : ($account->is_admin ? ($request->author ?? null) : $account->employee);
    if ($revision) {
        $index = byId($plan->requests, $request->id);
        $previous = $plan->requests[$index];
        check(!isset($previous->recipient));
        if ($previous->status !== 'Venter på svar') respond(409, ['error' => 'Forslaget er allerede behandlet.']);
        $author = $previous->author;
    } else {
        check(!in_array($request->id, array_column($plan->requests, 'id'), true));
    }
    check($direct || in_array($author, $plan->people, true));
    $before = new stdClass();
    foreach ($request->after as $day => $shifts) {
        check((string)(int)$day === (string)$day && validDay((int)$day));
        validateShifts($shifts, $plan);
        $before->{$day} = working($plan, (int)$day);
    }
    $record = (object)['id' => $request->id, 'author' => $author, 'note' => $request->note,
        'before' => $before, 'after' => $request->after, 'direct' => $direct,
        'status' => $direct ? 'Godkjent' : 'Venter på svar'];
    if ($revision) {
        $record->revised = true;
        $record->history = $previous->history ?? [];
        $record->history[] = (object)['editedBy' => $account->login, 'editedAt' => gmdate('c'),
            'note' => $previous->note, 'before' => $previous->before, 'after' => $previous->after];
        $plan->requests[$index] = $record;
    } else $plan->requests[] = $record;
    if ($direct) reconcile($plan);
}

function changePassword(PDO $db, object $account, string $digest, object $input): void {
    $current = $input->password ?? null;
    $next = $input->newPassword ?? null;
    if (!is_string($current) || !password_verify($current, $account->password_hash)) {
        usleep(450000);
        respond(403, ['error' => 'Nåværende passord er feil.']);
    }
    if (!is_string($next) || strlen($next) < 12 || strlen($next) > 72 || str_contains($next, "\0")
        || password_verify($next, $account->password_hash)) {
        respond(422, ['error' => 'Velg et annet passord på 12–72 byte.']);
    }
    $hash = password_hash($next, PASSWORD_DEFAULT);
    $db->beginTransaction();
    $update = $db->prepare('UPDATE assistia_accounts SET password_hash=? WHERE login=? AND password_hash=?');
    $update->execute([$hash, $account->login, $account->password_hash]);
    if (!$update->rowCount()) {
        $db->rollBack();
        respond(409, ['error' => 'Passordet er allerede endret. Logg inn på nytt.']);
    }
    $db->prepare('DELETE FROM assistia_sessions WHERE login=? AND digest<>?')->execute([$account->login, $digest]);
    $db->commit();
}

if (PHP_SAPI === 'cli') return;

try {
    if ($_SERVER['REQUEST_METHOD'] === 'GET') respond(200, ['service' => 'Assistia', 'version' => 1]);
    if ($_SERVER['REQUEST_METHOD'] !== 'POST') respond(405, []);
    $raw = file_get_contents('php://input', false, null, 0, 4194305);
    if (strlen($raw) > 4194304) respond(413, []);
    $input = json_decode($raw, false, 64);
    check(is_object($input));
    $db = database();
    $action = $input->action ?? '';
    $response = [];
    if ($action === 'register') {
        registerEmployee($db, $input);
        $action = 'login';
    }
    if ($action === 'login') {
        $query = $db->prepare('SELECT * FROM assistia_accounts WHERE login=?');
        $query->execute([$input->login ?? '']);
        $account = $query->fetch();
        if (!$account || !password_verify($input->password ?? '', $account->password_hash)) {
            usleep(450000);
            respond(401, ['error' => 'Feil brukernavn eller passord.']);
        }
        $response['token'] = bin2hex(random_bytes(32));
        $db->exec('DELETE FROM assistia_sessions WHERE expires < UTC_TIMESTAMP()');
        $db->prepare('INSERT INTO assistia_sessions VALUES(?,?,DATE_ADD(UTC_TIMESTAMP(), INTERVAL 12 HOUR))')
            ->execute([hash('sha256', $response['token']), $account->login]);
    } else {
        $digest = hash('sha256', $input->token ?? '');
        $query = $db->prepare('SELECT a.* FROM assistia_accounts a JOIN assistia_sessions s ON a.login=s.login
            WHERE s.digest=? AND s.expires > UTC_TIMESTAMP()');
        $query->execute([$digest]);
        $account = $query->fetch();
        if (!$account) respond(401, ['error' => 'Logg inn på nytt.']);
        if ($action === 'password') {
            changePassword($db, $account, $digest, $input);
            respond(200, ['ok' => true]);
        }
        if ($action === 'invite' || $action === 'revoke') invitation($db, $account, $input);
        if ($action === 'logout') {
            $db->prepare('DELETE FROM assistia_sessions WHERE digest=?')->execute([$digest]);
            respond(200, ['ok' => true]);
        }
    }
    if ($action === 'changes') {
        $current = (int)$db->query('SELECT revision FROM assistia_schedule WHERE id=1')->fetchColumn();
        if (($input->revision ?? null) === $current) respond(200, ['unchanged' => true]);
        $action = 'load';
    }
    $row = $db->query('SELECT * FROM assistia_schedule WHERE id=1')->fetch();
    $plan = json_decode($row->plan, false, 64, JSON_THROW_ON_ERROR);
    foreach ($plan->types as $type) defaultTypeTimes($type);
    $revision = (int)$row->revision;
    $plan->colors = assistantColors($plan);
    if ($action === 'pdf') {
        check(validDay($input->week ?? null) && $input->week % 7 === 0 && is_bool($input->official ?? null));
        if (($input->revision ?? null) !== $revision) respond(409, ['error' => 'Oppdater turnusen før eksport.']);
        require __DIR__ . '/pdf.php';
        $data = schedulePDF($plan, $input->week, $input->official);
        header('Content-Type: application/pdf');
        echo $data;
        exit;
    }
    if ($action === 'save') respond(426, ['error' => 'Oppdater Assistia for å lagre endringer.']);
    if (in_array($action, ['change', 'propose', 'internal', 'revise', 'swap'], true)) {
        if ($action === 'change' && !$account->is_admin) respond(403, ['error' => 'Kun administrator.']);
        if (($input->revision ?? null) !== $revision) respond(409, ['error' => 'Turnusen er endret. Oppdater før du prøver igjen.']);
        if ($action === 'change') {
            $previousPeople = $plan->people;
            check(is_object($input->change ?? null));
            applyChange($plan, $input->change, $account->login);
        } elseif ($action === 'swap') {
            check(is_object($input->change ?? null));
            employeeSwap($plan, $input->change, $account, $account->is_admin ? [] : swapPartners($db, $account));
        } else {
            proposal($input, $plan, $account);
        }
        $db->beginTransaction();
        $query = $db->prepare('UPDATE assistia_schedule SET plan=?, revision=revision+1 WHERE id=1 AND revision=?');
        $query->execute([json_encode($plan, JSON_THROW_ON_ERROR), $revision]);
        if (!$query->rowCount()) respond(409, ['error' => 'Oppdater turnusen og prøv igjen.']);
        if ($action === 'change') {
            foreach (array_diff($previousPeople, $plan->people) as $removed) {
                $db->prepare('DELETE FROM assistia_invitations WHERE employee=?')->execute([$removed]);
                if ($input->change->delete) {
                    $db->prepare('DELETE FROM assistia_accounts WHERE employee=? AND is_admin=0')->execute([$removed]);
                } else {
                    $db->prepare('UPDATE assistia_accounts SET employee=? WHERE employee=? AND is_admin=0')
                        ->execute([$input->change->name, $removed]);
                }
            }
        }
        $db->commit();
        $revision++;
    } elseif (!in_array($action, ['login', 'load'], true)) {
        respond(400, []);
    }
    if (!$account->is_admin) {
        $plan->drafts = [];
        $plan->swapPartners = swapPartners($db, $account);
        $plan->requests = array_values(array_filter($plan->requests,
            fn($r) => !($r->direct ?? false) && ($r->author === $account->employee
                || (isset($r->recipient) && $r->recipient === $account->employee))));
    }
    foreach ($plan->requests as $request) unset($request->history);
    respond(200, $response + ['plan' => $plan, 'revision' => $revision,
        'admin' => (bool)$account->is_admin, 'employee' => $account->employee]);
} catch (Throwable $e) {
    respond(500, ['error' => 'Kunne ikke behandle forespørselen.']);
}
