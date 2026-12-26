import 'package:flutter_test/flutter_test.dart';
import 'package:weekly_budget/data/models.dart';
import 'package:weekly_budget/data/sorter.dart';

import 'fake_bridge.dart';

InboxTransaction item(String id) => InboxTransaction(id: id, date: '2026-12-20', amount: -100, payee: 'Shop $id', account: 'Checking');
const food = Choice.category('Food', 'Food'), fun = Choice.category('Fun', 'Fun');
const half = Choice.split([{'categoryId': 'Food', 'percent': 50}, {'categoryId': 'Fun'}], 'two budgets');

void main() {
  late FakeBridge bridge;
  late Sorter s;
  var saved = 0;
  setUp(() {
    bridge = FakeBridge();
    saved = 0;
    s = Sorter(bridge.client, onSaved: () => saved++)..update([item('a'), item('b'), item('c')]);
  });
  Future<void> rest() => Future<void>.delayed(const Duration(milliseconds: 20));

  test('picks are saved in the background and the next one shows at once', () async {
    s.pick(food);
    expect(s.current!.id, 'b');
    expect(s.isSaved(item('a')), isFalse);
    s.pick(half);
    s.skip();
    expect([s.current, s.skipped, s.unsorted, s.total], [null, 1, 1, 3]);
    await rest();
    expect(bridge.sent, ['/transactions/a/category {"categoryId":"Food"}', '/transactions/b/split {"parts":[{"categoryId":"Food","percent":50},{"categoryId":"Fun"}]}']);
    expect(s.isSaved(item('a')), isTrue);
    expect(saved, 1);
  });

  test('undo puts the last one back, on the server too', () async {
    s.pick(half);
    await rest();
    s.undo();
    expect(s.current!.id, 'a');
    s.pick(fun);
    await rest();
    expect(bridge.sent.skip(1), ['/transactions/a/uncategorize {"split":true}', '/transactions/a/category {"categoryId":"Fun"}']);
  });

  test('undoing before the save went out still ends uncategorized', () async {
    s.pick(food);
    s.undo();
    await rest();
    expect(bridge.sent.where((p) => p.contains('/category')).length, bridge.sent.where((p) => p.contains('uncategorize')).length);
    expect(s.isSaved(item('a')), isFalse);
  });

  test('a purchase that could not be saved comes back to the list', () async {
    bridge.failWrites = true;
    s.pick(food);
    await rest();
    expect(s.queue.map((t) => t.id), ['b', 'c', 'a']);
    expect(s.log, isEmpty);
    expect(s.problem, contains('back in the list'));
  });

  test('an undo that fails says where the purchase still is', () async {
    s.pick(food);
    await rest();
    bridge.failWrites = true;
    s.undo();
    await rest();
    expect(s.queue.map((t) => t.id), ['b', 'c']);
    expect(s.problem, contains('still in Food'));
    expect(s.log.single.choice, food);
  });

  test('a fresh list keeps the place, and never brings back what was just sorted', () async {
    s.skip();
    s.pick(food);
    s.update([item('new'), item('a'), item('b'), item('c')]); // read before b was saved
    expect(s.queue.map((t) => t.id), ['c', 'new']);
    expect(s.skipped, 1);
    s.pick(food);
    s.skip();
    s.again();
    expect(s.queue.map((t) => t.id), ['a', 'new']);
  });

  test('a purchase someone else sorted first keeps their choice and is not asked again', () async {
    bridge.conflictNow = 'Fun';
    s.pick(food);
    await rest();
    expect(s.queue.map((t) => t.id), ['b', 'c']);
    expect(s.log, isEmpty);
    expect(s.problem, contains('already sorted into Fun'));
  });

  test('undo leaves a purchase alone that someone else changed since', () async {
    s.pick(food);
    await rest();
    bridge.conflictNow = 'Fun';
    s.undo();
    await rest();
    expect(s.queue.map((t) => t.id), ['b', 'c']);
    expect(s.isSaved(item('a')), isFalse);
    expect(s.problem, contains('changed on another phone'));
  });
}
