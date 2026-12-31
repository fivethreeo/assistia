<?php
declare(strict_types=1);
require __DIR__ . '/api.php';

function verify(bool $result): void {
    if (!$result) throw new RuntimeException('Schedule invariant failed.');
}

$plan = json_decode(file_get_contents(__DIR__ . '/seed.json'), false, 64, JSON_THROW_ON_ERROR);
$original = official($plan, -1);
$first = clone $original[1];
$second = clone $first;
$first->person = 'Sara';
$first->end = 240;
$second->id = 'ef338d57-7a0b-49ab-860c-015dbda4969a';
$second->person = 'Liv';
$second->start = 240;
$second->nextDay = true;
$id = '05ee3915-6a80-42d8-b682-2f45d7fcb9ef';
$request = (object)['id' => $id, 'note' => '', 'after' => (object)[-1 => [$original[0], $first, $second], 2 => []]];
proposal((object)['request' => $request], $plan, (object)['employee' => 'Liv', 'is_admin' => false]);
verify(working($plan, -1) == $original);
applyChange($plan, (object)['kind' => 'decision', 'id' => $id, 'approve' => true]);
verify(official($plan, -1) == $original && working($plan, 2) === []);
verify(array_column(working($plan, -1), 'person') === [$original[0]->person, 'Sara', 'Liv']);
$reset = json_decode(json_encode($plan));
applyChange($reset, (object)['kind' => 'resetInternal', 'id' => $second->id, 'day' => -1], 'admin');
verify(working($reset, -1) == $original && !isset($reset->internalDays->{-1}) && working($reset, 2) === []);
verify($reset->requests[1]->before->{-1} == working($plan, -1) && $reset->requests[1]->after->{-1} == $original);
applyChange($reset, (object)['kind' => 'date', 'day' => -1, 'shifts' => []]);
verify(working($reset, -1) === [] && working($reset, 2) === [] && $reset->requests[0]->status === 'Godkjent');
applyChange($reset, (object)['kind' => 'reset', 'day' => -1]);
verify(working($reset, -1) == $original && working($reset, 2) === []);
applyChange($plan, (object)['kind' => 'date', 'day' => 2, 'shifts' => []]);
verify(working($plan, -1) == $original && $plan->requests[0]->status === 'Utgått');
applyChange($plan, (object)['kind' => 'reset', 'day' => 2]);
verify(count(working($plan, 2)) === 2);
$draft = clone $plan->base;
$draft->id = '8b0b225a-576f-4d48-b77f-4bed7dd52db6';
$draft->start = 9;
$draft->days[2] = [];
applyChange($plan, (object)['kind' => 'draft', 'draft' => $draft]);
verify(count(official($plan, 9)) === 2);
applyChange($plan, (object)['kind' => 'publish', 'draft' => $draft, 'all' => false, 'keep' => true]);
verify(official($plan, 9) === [] && activeRotation($plan, 8) === $plan->base);
applyChange($plan, (object)['kind' => 'template', 'day' => 10, 'shifts' => []]);
verify(official($plan, 52) === []);
applyChange($plan, (object)['kind' => 'person', 'original' => 'Emil', 'name' => 'Ola', 'delete' => false]);
verify(official($plan, 0)[0]->person === 'Ola');
applyChange($plan, (object)['kind' => 'withdraw', 'id' => $draft->id]);
verify(count(official($plan, 9)) === 2 && count($plan->drafts) === 1);
$plan = json_decode(file_get_contents(__DIR__ . '/seed.json'), false, 64, JSON_THROW_ON_ERROR);
$day = official($plan, 0);
$internal = clone $day[0];
$internal->person = 'Iver';
$direct = (object)['id' => $id, 'note' => '', 'after' => (object)[0 => [$internal, $day[1]]]];
proposal((object)['action' => 'internal', 'request' => $direct], $plan, (object)['login' => 'admin', 'is_admin' => true]);
verify(working($plan, 0)[0] == $internal && official($plan, 0) == $day && $plan->requests[0]->direct);
$night = clone $day[1];
$night->person = 'Liv';
$swap = (object)['id' => $second->id, 'note' => '', 'after' => (object)[0 => [$internal, $night]]];
proposal((object)['request' => $swap], $plan, (object)['employee' => 'Liv', 'is_admin' => false]);
$swap->note = 'Oppdatert';
$night = clone $night;
$night->person = 'Sara';
$swap->after = (object)[0 => [$internal, $night]];
proposal((object)['action' => 'revise', 'request' => $swap], $plan, (object)['login' => 'admin', 'is_admin' => true]);
verify(count($plan->requests) === 2 && $plan->requests[1]->author === 'Liv' && $plan->requests[1]->revised);
verify($plan->requests[1]->history[0]->after->{0}[1]->person === 'Liv' && $plan->requests[1]->note === 'Oppdatert');
verify(working($plan, 0)[1] == $day[1] && $plan->requests[1]->status === 'Venter på svar');
$rejected = json_decode(json_encode($plan));
applyChange($rejected, (object)['kind' => 'decision', 'id' => $swap->id, 'approve' => false]);
verify($rejected->requests[1]->status === 'Avslått' && working($rejected, 0) == [$internal, $day[1]]);
applyChange($plan, (object)['kind' => 'decision', 'id' => $swap->id, 'approve' => true, 'official' => true]);
verify(official($plan, 0) == [$day[0], $night] && working($plan, 0) == [$internal, $night]);
verify(official($plan, 42) == $day && $plan->requests[1]->official);
verify(mergeShifts(official($plan, 0), working($plan, 0), [$night]) === null);
$snapshot = json_encode([$plan->base, $plan->exceptions, $plan->internalDays, $plan->requests]);
$edit = (object)['kind' => 'type', 'original' => 'DV', 'name' => 'Dag', 'code' => 'DV', 'night' => false,
    'start' => 465, 'end' => 945];
applyChange($plan, $edit);
verify($plan->types[0]->start === 465 && $plan->types[0]->end === 945);
verify(json_encode([$plan->base, $plan->exceptions, $plan->internalDays, $plan->requests]) === $snapshot);
unset($edit->start, $edit->end);
applyChange($plan, $edit);
verify($plan->types[0]->start === 465 && $plan->types[0]->end === 945);
verify(!validTimes((object)['start' => 0, 'end' => 0]) && !validTimes((object)['start' => 1440, 'end' => 60]));
function rejected(int $code, callable $operation): void {
    try {
        $operation();
    } catch (RuntimeException $error) {
        verify($error->getCode() === $code);
        return;
    }
    throw new RuntimeException("Expected rejection $code");
}

$plan = json_decode(file_get_contents(__DIR__ . '/seed.json'));
$emil = (object)['employee' => 'Emil', 'is_admin' => false];
$sara = (object)['employee' => 'Sara', 'is_admin' => false];
$admin = (object)['login' => 'admin', 'is_admin' => true];
$pick = fn(int $day, int $index = 0) => (object)['day' => $day, 'id' => working($plan, $day)[$index]->id];
$command = (object)['kind' => 'swap', 'id' => $id, 'original' => 'Emil', 'recipient' => 'Sara',
    'picks' => [$pick(0), $pick(1), $pick(2)]];
$invalid = clone $command;
$invalid->picks[] = $pick(0, 1);
rejected(422, fn() => employeeSwap($plan, $invalid, $emil, ['Sara']));
$batch = (object)['kind' => 'reassign', 'id' => $id, 'recipient' => 'Liv',
    'picks' => [$pick(0), $pick(2), $pick(2, 1), $pick(42)]];
rejected(403, fn() => employeeSwap($plan, $batch, $emil, ['Liv']));
foreach ([false, true] as $official) {
    $direct = json_decode(json_encode($plan));
    $batch->official = $official;
    employeeSwap($direct, $batch, $admin, []);
    reconcile($direct);
    verify(array_column(working($direct, 2), 'person') === ['Liv', 'Liv']);
    verify(working($direct, 42)[0]->person === 'Liv' && working($direct, 0)[1]->person === 'Noah');
    verify(official($direct, 0)[0]->person === ($official ? 'Liv' : 'Emil'));
    verify(working($direct, 84)[0]->person === 'Emil' && count($direct->requests) === 1);
}
$batch->recipient = '';
$direct = json_decode(json_encode($plan));
employeeSwap($direct, $batch, $admin, []);
verify(!isset(working($direct, 0)[0]->person) && !isset(working($direct, 42)[0]->person));
$vacancy = clone $command;
$vacancy->recipient = '';
$vacancy->picks = [$pick(2, 1), $pick(0)];
rejected(422, fn() => employeeSwap($plan, $vacancy, $emil, ['Sara']));
foreach ([false, true] as $official) {
    $direct = json_decode(json_encode($plan));
    $vacancy->official = $official;
    employeeSwap($direct, $vacancy, $admin, []);
    reconcile($direct);
    verify(!isset(working($direct, 0)[0]->person) && working($direct, 2)[1]->person === 'Emil');
    verify(isset(official($direct, 0)[0]->person) === !$official
        && (official($direct, 2)[1]->person ?? null) === ($official ? 'Emil' : null));
}
$overlap = json_decode(json_encode($plan));
$extra = clone working($plan, 2)[0];
$extra->person = 'Emil';
$extra->end = 1380;
$overlap->exceptions->{2} = [$extra, working($plan, 2)[1]];
rejected(409, fn() => employeeSwap($overlap, $vacancy, $admin, []));
$command->official = true;
rejected(403, fn() => employeeSwap($plan, $command, $emil, ['Sara']));
foreach ([false, true] as $official) {
    $direct = json_decode(json_encode($plan));
    $command->official = $official;
    employeeSwap($direct, $command, $admin, []);
    verify(working($direct, 2)[0]->person === 'Emil' && official($direct, 0)[0]->person === ($official ? 'Sara' : 'Emil'));
}
$command->official = false;
$command->picks[0]->id = strtolower($command->picks[0]->id);
employeeSwap($plan, $command, $emil, ['Sara']);
verify(working($plan, 0)[0]->person === 'Emil');
$answer = (object)['kind' => 'answerSwap', 'id' => $id, 'approve' => true];
rejected(403, fn() => employeeSwap($plan, $answer, $emil, ['Sara']));
$stale = json_decode(json_encode($plan));
applyChange($stale, (object)['kind' => 'date', 'day' => 1, 'shifts' => []]);
rejected(409, fn() => employeeSwap($stale, $answer, $sara, ['Emil']));
verify(working($stale, 0)[0]->person === 'Emil' && working($stale, 2)[0]->person === 'Sara');
$conflict = json_decode(json_encode($plan));
$late = clone working($plan, 0)[1];
$late->person = 'Sara';
$late->end = 615;
applyChange($conflict, (object)['kind' => 'date', 'day' => -1, 'shifts' => [$late]]);
rejected(409, fn() => employeeSwap($conflict, $answer, $sara, ['Emil']));
verify(working($conflict, 2)[0]->person === 'Sara');
$conflict->requests = [];
rejected(409, fn() => employeeSwap($conflict, $command, $emil, ['Sara']));
$late->nextDay = true;
$late->start = 540;
rejected(409, fn() => employeeSwap($conflict, $command, $emil, ['Sara']));
$late->end = 600;
employeeSwap($conflict, $command, $emil, ['Sara']);
foreach ([false, true] as $official) {
    $approved = json_decode(json_encode($plan));
    applyChange($approved, (object)['kind' => 'decision', 'id' => $id, 'approve' => true, 'official' => $official], 'admin');
    verify(working($approved, 1)[0]->person === 'Sara' && official($approved, 2)[0]->person === ($official ? 'Emil' : 'Sara'));
}
$declined = json_decode(json_encode($plan));
$answer->approve = false;
employeeSwap($declined, $answer, $sara, ['Emil']);
verify($declined->requests[0]->status === 'Avslått' && working($declined, 0) == official($declined, 0));
$answer->approve = true;
employeeSwap($plan, $answer, $sara, ['Emil']);
verify(working($plan, 0)[0]->person === 'Sara' && working($plan, 1)[0]->person === 'Sara'
    && working($plan, 2)[0]->person === 'Emil' && official($plan, 0)[0]->person === 'Emil');
rejected(409, fn() => employeeSwap($plan, $answer, $sara, ['Emil']));
echo "Schedule commands passed.\n";
