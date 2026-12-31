<?php
declare(strict_types=1);

function activeRotation(object $plan, int $day): object {
    $rotation = $plan->base;
    foreach ($plan->scheduled as $candidate) {
        if ($candidate->start <= $day) $rotation = $candidate;
    }
    return $rotation;
}

function slot(object $rotation, int $day): int {
    $offset = $day - 7 * (int)floor($rotation->start / 7);
    $length = count($rotation->days);
    return (($offset % $length) + $length) % $length;
}

function official(object $plan, int $day): array {
    $rotation = activeRotation($plan, $day);
    return $plan->exceptions->{$day} ?? $rotation->days[slot($rotation, $day)];
}

function working(object $plan, int $day): array {
    return $plan->internalDays->{$day} ?? official($plan, $day);
}

function matchesSchedule(object $plan, object $request): bool {
    foreach ($request->before as $day => $shifts) {
        if ($shifts != working($plan, (int)$day)) return false;
    }
    return true;
}

function reconcile(object $plan): void {
    // Replay approvals in order; never apply just one half of a multi-day swap.
    $plan->internalDays = new stdClass();
    foreach ($plan->requests as $request) {
        if ($request->status !== 'Godkjent') continue;
        if (!matchesSchedule($plan, $request)) {
            $request->status = 'Utgått';
            continue;
        }
        foreach ($request->after as $day => $shifts) {
            if ($shifts == official($plan, (int)$day)) unset($plan->internalDays->{$day});
            else $plan->internalDays->{$day} = $shifts;
        }
    }
    foreach ($plan->requests as $request) {
        if ($request->status === 'Venter på svar' && !matchesSchedule($plan, $request)) {
            $request->status = 'Utgått';
        }
    }
}

function byId(array $items, string $id): int {
    $index = array_search($id, array_column($items, 'id'), true);
    if ($index === false) respond(409, ['error' => 'Oppføringen finnes ikke lenger.']);
    return $index;
}

function publishRotation(object $plan, object $draft, bool $all, bool $keep): void {
    if ($all) {
        array_push($plan->drafts, $plan->base, ...$plan->scheduled);
        $plan->base = $draft;
        $plan->scheduled = [];
    } else {
        foreach ($plan->scheduled as $i => $rotation) {
            if ($rotation->start === $draft->start) {
                $plan->drafts[] = $rotation;
                unset($plan->scheduled[$i]);
            }
        }
        $plan->scheduled[] = $draft;
        usort($plan->scheduled, fn($a, $b) => $a->start <=> $b->start);
    }
    if (!$keep) {
        foreach ($plan->exceptions as $day => $_) {
            if (activeRotation($plan, (int)$day)->id === $draft->id) unset($plan->exceptions->{$day});
        }
    }
}

function editEntry(object $plan, object $change): void {
    $person = $change->kind === 'person';
    $old = $change->original ?? null;
    $delete = $change->delete ?? false;
    $key = $person ? 'person' : 'code';
    $name = $change->name ?? null;
    $new = $person ? $name : ($change->code ?? null);
    $existing = $person ? $plan->people : array_column($plan->types, 'code');
    check(is_bool($delete) && ($old !== null ? in_array($old, $existing, true) : !$delete));
    if (!$delete) {
        check(is_string($name) && trim($name) !== '' && strlen($name) <= 150
            && is_string($new) && trim($new) !== '' && ($new === $old || !in_array($new, $existing, true)));
    }
    if ($person) {
        $plan->people = array_values(array_filter($existing, fn($p) => $p !== $old));
        if (!$delete) $plan->people[] = $new;
        sort($plan->people);
    } else {
        $plan->types = array_values(array_filter($plan->types, fn($type) => $type->code !== $old));
        if (!$delete) {
            check(is_bool($change->night ?? null));
            $plan->types[] = (object)['code' => $new, 'name' => $name, 'night' => $change->night];
        }
        check(count($plan->types) > 0);
    }
    if ($old === null) return;
    $groups = [$plan->exceptions];
    foreach ([$plan->base, ...$plan->scheduled, ...$plan->drafts] as $rotation) $groups[] = $rotation->days;
    foreach ($plan->requests as $request) {
        if ($person && !$delete && $request->author === $old) $request->author = $new;
        if ($delete && !$person && !in_array($request->status, ['Godkjent', 'Venter på svar'], true)) continue;
        $groups[] = $request->before;
        $groups[] = $request->after;
    }
    foreach ($groups as $days) {
        foreach ($days as $shifts) {
            foreach ($shifts as $shift) {
                if (($shift->{$key} ?? null) !== $old) continue;
                check(!$delete || $person);
                if ($delete) unset($shift->person);
                else $shift->{$key} = $new;
            }
        }
    }
}

function applyChange(object $plan, object $change): void {
    $id = $change->id ?? '';
    $day = $change->day ?? null;
    switch ($change->kind ?? '') {
    case 'date':
    case 'template':
    case 'reset':
        check(validDay($day));
        if ($change->kind === 'reset') unset($plan->exceptions->{$day});
        elseif ($change->kind === 'date') $plan->exceptions->{$day} = $change->shifts;
        else {
            $rotation = activeRotation($plan, $day);
            $rotation->days[slot($rotation, $day)] = $change->shifts;
        }
        break;
    case 'draft':
    case 'publish':
        $draft = $change->draft ?? null;
        check(is_object($draft) && is_string($draft->id ?? null)
            && preg_match('/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/iD', $draft->id)
            && !in_array($draft->id, array_column([$plan->base, ...$plan->scheduled], 'id'), true));
        $plan->drafts = array_values(array_filter($plan->drafts, fn($r) => $r->id !== $draft->id));
        if ($change->kind === 'draft') $plan->drafts[] = $draft;
        else {
            check(is_bool($change->all ?? null) && is_bool($change->keep ?? null) && validDay($draft->start ?? null));
            publishRotation($plan, $draft, $change->all, $change->keep);
        }
        break;
    case 'removeDraft':
        array_splice($plan->drafts, byId($plan->drafts, $id), 1);
        break;
    case 'withdraw':
        $plan->drafts[] = array_splice($plan->scheduled, byId($plan->scheduled, $id), 1)[0];
        break;
    case 'person':
    case 'type':
        editEntry($plan, $change);
        break;
    case 'decision':
        $index = byId($plan->requests, $id);
        $request = $plan->requests[$index];
        check(is_bool($change->approve ?? null) && $request->status === 'Venter på svar');
        array_splice($plan->requests, $index, 1);
        $request->status = $change->approve ? 'Godkjent' : 'Avslått';
        $plan->requests[] = $request;
        break;
    default:
        respond(422, ['error' => 'Ukjent endring.']);
    }
    $plan->internalDays = new stdClass();
    validatePlan($plan);
    reconcile($plan);
}
