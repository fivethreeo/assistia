<?php
declare(strict_types=1);

function swapPartners(PDO $db, object $account): array {
    $query = $db->prepare('SELECT DISTINCT employee FROM assistia_accounts
        WHERE is_admin=0 AND employee IS NOT NULL AND employee<>? ORDER BY employee');
    $query->execute([$account->employee]);
    return $query->fetchAll(PDO::FETCH_COLUMN);
}

function swapInterval(int $day, object $shift): array {
    $start = ($day + (int)$shift->nextDay) * 1440 + $shift->start;
    return [$start, $start + ($shift->end - $shift->start + 1440) % 1440];
}

function swapConflict(object $plan, object $request, array $merged, bool $official = false): ?string {
    $label = function ($minutes) {
        $day = (int)floor($minutes / 1440);
        $time = $minutes - $day * 1440;
        return (new DateTimeImmutable('2024-01-01'))->modify("$day days")->format('d.m.Y')
            . sprintf(' %02d:%02d', intdiv($time, 60), $time % 60);
    };
    foreach ($merged as $day => $shifts) {
        $before = array_column($request->before->{$day}, null, 'id');
        $after = array_column($request->after->{$day}, null, 'id');
        foreach ($shifts as $shift) {
            if (!isset($shift->person)) continue;
            if (($after[$shift->id]->person ?? null) === ($before[$shift->id]->person ?? null)) continue;
            [$start, $end] = swapInterval($day, $shift);
            // A split segment can start the following day and cross another midnight.
            for ($d = $day - 2; $d <= $day + 2; $d++) {
                foreach ($merged[$d] ?? ($official ? official($plan, $d) : working($plan, $d)) as $other) {
                    if (($other->person ?? null) !== $shift->person || ($day === $d && $shift->id === $other->id)) continue;
                    [$from, $to] = swapInterval($d, $other);
                    if ($start < $to && $from < $end) {
                        return "Overlapp for {$shift->person}: {$shift->code} {$label($start)}–{$label($end)}"
                            . " og {$other->code} {$label($from)}–{$label($to)}.";
                    }
                }
            }
        }
    }
    return null;
}

function employeeSwap(object $plan, object $command, object $account, array $partners): void {
    $admin = (bool)$account->is_admin;
    $replace = ($command->kind ?? '') === 'reassign';
    if ($replace && !$admin) respond(403, ['error' => 'Kun administrator kan erstatte assistenter.']);
    $me = $admin ? ($command->original ?? null) : ($account->employee ?? null);
    if (!$replace) check(is_string($me) && in_array($me, $plan->people, true));
    check(is_bool($command->official ?? false));
    $official = $command->official ?? false;
    if (!$admin && $official) respond(403, ['error' => 'Kun administrator kan endre offisiell turnus.']);
    $id = $command->id ?? null;
    check(is_string($id) && preg_match('/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/iD', $id));
    if (($command->kind ?? '') === 'answerSwap') {
        $index = byId($plan->requests, $id);
        $request = $plan->requests[$index];
        if ($admin || ($request->recipient ?? null) !== $me) respond(403, ['error' => 'Kun mottakeren kan svare her.']);
        check(is_bool($command->approve ?? null));
        if ($request->status !== 'Venter på svar') respond(409, ['error' => 'Byttet er allerede behandlet eller utgått.']);
        if ($command->approve && !in_array($request->author, $partners, true)) {
            respond(409, ['error' => 'Byttet er ikke lenger tilgjengelig.']);
        }
        applyChange($plan, (object)['kind' => 'decision', 'id' => $id, 'approve' => $command->approve], $me);
        return;
    }

    $partner = $command->recipient ?? null;
    $picks = $command->picks ?? null;
    $note = $command->note ?? '';
    check(($replace || ($command->kind ?? '') === 'swap') && !in_array($id, array_column($plan->requests, 'id'), true)
        && is_string($partner) && ($replace || $partner !== $me) && ($admin || in_array($partner, $partners, true))
        && (($admin && $partner === '') || in_array($partner, $plan->people, true))
        && is_string($note) && strlen($note) <= 2000
        && is_array($picks) && count($picks) >= ($replace ? 1 : 2) && count($picks) <= 4200);
    $before = new stdClass();
    $after = new stdClass();
    $owners = [];
    $seen = [];
    foreach ($picks as $pick) {
        check(validDay($pick->day ?? null) && is_string($pick->id ?? null));
        $day = $pick->day;
        $before->{$day} ??= $official ? official($plan, $day) : working($plan, $day);
        $after->{$day} ??= $before->{$day};
        // Native UUID encoders can change the case of a stored identifier.
        $index = array_search(strtoupper($pick->id), array_map('strtoupper', array_column($before->{$day}, 'id')), true);
        if ($index === false) respond(409, ['error' => 'Vakten finnes ikke lenger.']);
        check(!isset($seen[$day][$index]));
        $seen[$day][$index] = true;
        $shift = clone $before->{$day}[$index];
        // An empty recipient represents an open shift, never an employee name.
        $owner = $shift->person ?? '';
        if (!$replace) check(in_array($owner, [$me, $partner], true));
        $owners[$owner] = true;
        $destination = $replace || $owner === $me ? $partner : $me;
        if ($destination === '') unset($shift->person);
        else $shift->person = $destination;
        $after->{$day}[$index] = $shift;
    }
    if ($replace) {
        check(count($owners) > 1 || !isset($owners[$partner]));
        $note = 'Erstatt assistent: ' . ($partner === '' ? 'Ledig' : $partner);
    } else check(count($owners) === 2);
    $request = (object)['id' => $id, 'author' => $replace ? $account->login : $me, 'note' => $note,
        'before' => $before, 'after' => $after, 'status' => 'Venter på svar', 'official' => false];
    if (!$replace) $request->recipient = $partner;
    if ($conflict = swapConflict($plan, $request, (array)$after, $official)) respond(409, ['error' => $conflict]);
    $plan->requests[] = $request;
    if ($admin) {
        $request->direct = true;
        $request->decidedBy = $account->login;
        $request->official = $official;
        $request->status = 'Godkjent';
        if ($official) foreach ($after as $day => $shifts) $plan->exceptions->{$day} = $shifts;
        reconcile($plan);
        if ($official) checkWorkingSwap($plan, $request);
        validatePlan($plan);
    }
}

function checkWorkingSwap(object $plan, object $request): void {
    $days = [];
    foreach ($request->after as $day => $_) $days[$day] = working($plan, (int)$day);
    if ($conflict = swapConflict($plan, $request, $days)) respond(409, ['error' => $conflict]);
}
