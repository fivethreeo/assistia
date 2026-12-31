<?php
declare(strict_types=1);

function defaultTypeTimes(object $type): void {
    $type->start ??= $type->night ? 1320 : 600;
    $type->end ??= $type->night ? 600 : 1320;
}

function assistantColors(object $plan): object {
    $colors = $plan->colors ?? new stdClass();
    foreach ($plan->people as $index => $name) $colors->{$name} ??= $index % 8;
    return $colors;
}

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

// A proposal is a pair of day snapshots. Only changed shift IDs belong to it.
function mergeShifts(array $current, array $before, array $after): ?array {
    $old = array_column($before, null, 'id');
    $new = array_column($after, null, 'id');
    $result = array_column($current, null, 'id');
    foreach ($old + $new as $id => $_) {
        $from = $old[$id] ?? null;
        $to = $new[$id] ?? null;
        if ($from == $to) continue;
        if (($result[$id] ?? null) != $from) return null;
        if ($to === null) unset($result[$id]);
        elseif ($from !== null) $result[$id] = $to;
    }
    // Place new split segments after their predecessor, without resurrecting removed shifts.
    $previous = null;
    foreach ($after as $shift) {
        if (!isset($old[$shift->id])) {
            $position = $previous === null ? 0 : array_search($previous, array_keys($result), true) + 1;
            $result = array_slice($result, 0, $position, true) + [$shift->id => $shift]
                + array_slice($result, $position, null, true);
        }
        if (isset($result[$shift->id])) $previous = $shift->id;
    }
    return array_values($result);
}

function mergeRequest(object $plan, object $request, bool $official = false, array $reset = [], int $index = 0): ?array {
    $merged = [];
    foreach ($request->before as $day => $before) {
        if (($reset[$day] ?? -1) >= $index) continue;
        $current = $official ? official($plan, (int)$day) : working($plan, (int)$day);
        $shifts = mergeShifts($current, $before, $request->after->{$day});
        if ($shifts === null) {
            if ($official) {
                $date = (new DateTimeImmutable('2024-01-01'))->modify("$day days")->format('d.m.Y');
                respond(409, ['error' => "Konflikt $date: Vakten er ulik i offisiell turnus og arbeidsplanen. Ingen datoer ble endret."]);
            }
            return null;
        }
        $merged[$day] = $shifts;
    }
    return $merged;
}

function reconcile(object $plan): void {
    // A reset detaches just that date from older approvals, retaining the original history.
    $reset = [];
    foreach ($plan->requests as $index => $request) {
        if (isset($request->resetDay)) $reset[$request->resetDay] = $index;
    }
    $plan->internalDays = new stdClass();
    foreach ($plan->requests as $index => $request) {
        if ($request->status !== 'Godkjent' || ($request->official ?? false)) continue;
        $merged = mergeRequest($plan, $request, false, $reset, $index);
        if ($merged === null) {
            $request->status = 'Utgått';
            continue;
        }
        foreach ($merged as $day => $shifts) {
            if ($shifts == official($plan, (int)$day)) unset($plan->internalDays->{$day});
            else $plan->internalDays->{$day} = $shifts;
        }
    }
    foreach ($plan->requests as $request) {
        if ($request->status !== 'Venter på svar') continue;
        $merged = mergeRequest($plan, $request);
        if ($merged === null) {
            $request->status = 'Utgått';
        } else {
            foreach ($merged as $day => $shifts) {
                $request->before->{$day} = working($plan, $day);
                $request->after->{$day} = $shifts;
            }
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
        $colors = assistantColors($plan);
        $color = $change->color ?? ($colors->{$old} ?? count($existing) % 8);
        check(is_int($color) && $color >= 0 && $color < 8);
        if ($old !== null) unset($colors->{$old});
        if (!$delete) $colors->{$new} = $color;
        $plan->colors = $colors;
        $plan->people = array_values(array_filter($existing, fn($p) => $p !== $old));
        if (!$delete) $plan->people[] = $new;
        sort($plan->people);
    } else {
        $index = $old === null ? count($plan->types) : array_search($old, $existing, true);
        if ($delete) {
            array_splice($plan->types, $index, 1);
        } else {
            check(is_bool($change->night ?? null));
            $type = (object)['code' => $new, 'name' => $name, 'night' => $change->night];
            if (property_exists($change, 'start') || property_exists($change, 'end')) {
                check(validTimes($change));
                $type->start = $change->start;
                $type->end = $change->end;
            } elseif ($old !== null) {
                // Older clients send only the name, code and day/night classification.
                $type->start = $plan->types[$index]->start ?? null;
                $type->end = $plan->types[$index]->end ?? null;
            }
            defaultTypeTimes($type);
            $plan->types[$index] = $type;
        }
        check(count($plan->types) > 0);
    }
    if ($old === null) return;
    $groups = [$plan->exceptions];
    foreach ([$plan->base, ...$plan->scheduled, ...$plan->drafts] as $rotation) $groups[] = $rotation->days;
    foreach ($plan->requests as $request) {
        if ($person && isset($request->recipient) && ($request->recipient === $old || $request->author === $old)) {
            if ($delete && $request->status === 'Venter på svar') $request->status = 'Utgått';
            if (!$delete && $request->recipient === $old) $request->recipient = $new;
        }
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

function applyChange(object $plan, object $change, ?string $admin = null): void {
    $id = $change->id ?? '';
    $day = $change->day ?? null;
    switch ($change->kind ?? '') {
    case 'resetInternal':
        check($admin !== null && validDay($day) && isset($plan->internalDays->{$day})
            && is_string($id) && preg_match('/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/iD', $id)
            && !in_array($id, array_column($plan->requests, 'id'), true));
        $plan->requests[] = (object)['id' => $id, 'author' => $admin, 'direct' => true,
            'resetDay' => $day, 'status' => 'Godkjent', 'note' => 'Tilbakestilt til offisiell turnus',
            'before' => (object)[$day => working($plan, $day)], 'after' => (object)[$day => official($plan, $day)]];
        break;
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
        check(is_bool($change->official ?? false));
        $request->official = $change->approve && ($change->official ?? false);
        $merged = $change->approve ? mergeRequest($plan, $request) : [];
        if ($merged === null) {
            respond(409, ['error' => 'Vakten er endret i arbeidsplanen. Ingen datoer ble endret.']);
        }
        if (isset($request->recipient)) {
            $request->decidedBy = $admin;
            if ($conflict = swapConflict($plan, $request, $merged)) respond(409, ['error' => $conflict]);
        }
        if ($request->official) {
            $published = mergeRequest($plan, $request, true);
            if (isset($request->recipient) && ($conflict = swapConflict($plan, $request, $published, true))) {
                respond(409, ['error' => $conflict]);
            }
            foreach ($published as $date => $shifts) {
                $plan->exceptions->{$date} = $shifts;
            }
        }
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
    if (isset($request->recipient) && $request->official) checkWorkingSwap($plan, $request);
    validatePlan($plan);
}
