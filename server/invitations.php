<?php
declare(strict_types=1);

function invitation(PDO $db, object $account, object $input): never {
    if (!$account->is_admin) respond(403, ['error' => 'Kun administrator.']);
    $employee = $input->employee ?? null;
    $db->beginTransaction();
    $plan = json_decode($db->query('SELECT plan FROM assistia_schedule WHERE id=1 FOR UPDATE')->fetchColumn());
    if (!is_string($employee) || strlen($employee) > 150 || !in_array($employee, $plan->people, true)) {
        respond(422, ['error' => 'Velg en medarbeider i gjeldende turnus.']);
    }
    $db->prepare('DELETE FROM assistia_invitations WHERE employee=?')->execute([$employee]);
    if ($input->action === 'revoke') {
        $db->commit();
        respond(200, ['ok' => true]);
    }
    $existing = $db->prepare('SELECT 1 FROM assistia_accounts WHERE employee=?');
    $existing->execute([$employee]);
    if ($existing->fetchColumn()) respond(409, ['error' => 'Medarbeideren har allerede en konto.']);
    $code = bin2hex(random_bytes(32));
    $db->prepare('INSERT INTO assistia_invitations VALUES(?,?,DATE_ADD(UTC_TIMESTAMP(), INTERVAL 7 DAY))')
        ->execute([$employee, hash('sha256', $code)]);
    $db->commit();
    // Fragments stay out of web server logs and link-preview requests.
    respond(200, ['link' => 'https://webeasy.cavabonga.no/assistia/invite#' . $code]);
}

function registerEmployee(PDO $db, object $input): void {
    $login = $input->login ?? null;
    $password = $input->password ?? null;
    $code = $input->invite ?? null;
    if (!is_string($login) || !preg_match('/^[a-zA-Z0-9._-]{3,100}$/D', $login)
        || !is_string($password) || strlen($password) < 12 || strlen($password) > 72 || str_contains($password, "\0")) {
        respond(422, ['error' => 'Bruk 3–100 tegn i brukernavnet (a–z, 0–9, punktum, _ eller -) og 12–72 byte i passordet.']);
    }
    if (!is_string($code) || !preg_match('/^[a-f0-9]{64}$/D', $code)) {
        respond(422, ['error' => 'Ugyldig invitasjonslenke.']);
    }
    $db->beginTransaction();
    $plan = json_decode($db->query('SELECT plan FROM assistia_schedule WHERE id=1 FOR UPDATE')->fetchColumn());
    $query = $db->prepare('SELECT employee FROM assistia_invitations
        WHERE digest=? AND expires > UTC_TIMESTAMP() FOR UPDATE');
    $query->execute([hash('sha256', $code)]);
    $employee = $query->fetchColumn();
    $existing = $db->prepare('SELECT 1 FROM assistia_accounts WHERE employee=?');
    $existing->execute([$employee]);
    if (!$employee || !in_array($employee, $plan->people, true) || $existing->fetchColumn()) {
        respond(410, ['error' => 'Invitasjonen er ugyldig, utløpt eller brukt. Be om en ny lenke.']);
    }
    try {
        $db->prepare('INSERT INTO assistia_accounts (login,password_hash,employee,is_admin) VALUES(?,?,?,0)')
            ->execute([$login, password_hash($password, PASSWORD_DEFAULT), $employee]);
    } catch (PDOException $e) {
        $db->rollBack();
        if ($e->getCode() === '23000') respond(409, ['error' => 'Brukernavnet er opptatt.']);
        throw $e;
    }
    $db->prepare('DELETE FROM assistia_invitations WHERE employee=?')->execute([$employee]);
    $db->commit();
}
