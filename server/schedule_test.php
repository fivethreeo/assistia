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
echo "Schedule commands passed.\n";
