# TxChunk and TxQueue

Part XIII (M13) of the [Leffect specifications](README.md).

## 116. TxChunk

A TxChunk holds a list in a TxRef (TxChunk.ts). v4's list is a Chunk,
which is immutable and shares structure. Leffect's is a list with `n`,
like a stream's chunk (§99.6), except that it may be empty. The TxChunk
owns its lists: every list that goes in is copied, and every list that
comes out is a copy. So no TxChunk function hands a caller a list that a
journal entry or the TxRef holds (§112.5, decision 186). The public
field `ref` gives the TxRef itself (§112.6).

| Function | Semantics |
|---|---|
| `make(list)`, `fromIterable(list)` | A new TxChunk holding a copy of `list` (TxChunk.ts 127, 206). v4's `make` takes a Chunk and `fromIterable` an iterable. Both take lists in Leffect. |
| `empty()` | A new TxChunk holding an empty list (TxChunk.ts 164). |
| `makeUnsafe(ref)` | A TxChunk on `ref`, a TxRef that holds a list (TxChunk.ts 232). The caller doesn't change that list. |
| `get(c)` | A copy of the list (TxChunk.ts 498). |
| `set(c, list)` | Writes a copy of `list` (TxChunk.ts 531). |
| `modify(c, f)` | `f` gets a copy of the list, and returns a result and a new list. Writes a copy of the new list, and succeeds with the result (TxChunk.ts 292). |
| `update(c, f)` | `f` gets a copy of the list, and returns a new list. Writes a copy of it (TxChunk.ts 404). |
| `append(c, a)`, `prepend(c, a)` | Adds `a` at the end, or at the start (TxChunk.ts 631, 729). |
| `appendAll(c, list)`, `prependAll(c, list)` | Adds the elements of `list`, in their order, at the end, or at the start (TxChunk.ts 1473, 1575). |
| `concat(c, other)` | Appends the list of `other`, another TxChunk, in one transaction (TxChunk.ts 1680). |
| `take(c, n)`, `drop(c, n)` | Keeps the first `n` elements, or removes them (TxChunk.ts 915, 1013). `n` rounds down. `take` of 0 or less empties the list, and `drop` of 0 or less changes nothing. |
| `slice(c, i, j)` | Keeps the elements at positions `i` to `j`, counting from 1, `j` included. It is v4's `slice(c, i - 1, j)`, which is `take(drop(c, i - 1), j - i + 1)` with the rules above (TxChunk.ts 1111, decision 187). |
| `map(c, f)` | Replaces each element `a` with `f(a, i)`, `i` from 1 (TxChunk.ts 1211). |
| `filter(c, predicate)` | Keeps the elements `a` for which `predicate(a, i)` is truthy (TxChunk.ts 1311). |
| `size(c)`, `isEmpty(c)`, `isNonEmpty(c)` | The length, and whether it is 0 (TxChunk.ts 824). |
| `isTxChunk(value)` | Whether `value` is a TxChunk (TxChunk.ts 257). |

From `{1, 2, 3, 4, 5, 6}`, `slice(c, 2, 4)` keeps `{2, 3, 4}`, which is
v4's `slice(1, 4)`. `slice(c, 5, 2)` keeps nothing, and `slice(c, 3, 100)`
keeps `{3, 4, 5, 6}`. `take(c, 2.5)` keeps `{1, 2}`, and `drop(c, 2.5)`
keeps `{3, 4, 5, 6}` (`m13-queue.out`, "TxChunk: slice and counts").

**Size counts as a write.** v4's `size`, `isEmpty` and `isNonEmpty` are
`modify` calls that write the list back unchanged. So a transaction that
calls one has written the TxChunk. Its commit doesn't change the
version, because the value is the same, but it wakes the TxChunk's
waiters, which rerun (§113.3). In `m13-quirks.out`, the entry is
`written = true` ("TxChunk.size counts as a write"), and a taker waiting
on an empty TxQueue reruns when another fiber calls `TxQueue.size`
("TxQueue.size wakes a waiting taker"). Leffect keeps this, so that
attempts and wakeups count as v4's do (decision 194).

Each change makes a new list, so it costs O(n) in the list's length,
where v4's Chunk shares structure (§15).

## 117. TxQueue

A TxQueue holds its messages in a TxChunk and its state in a TxRef
(TxQueue.ts). Its fields `strategy`, `capacity`, `items` and `stateRef`
are public, as v4's `TxQueueState` makes them (§112.6).

### 117.1 States and strategies

A TxQueue is in one of three states, as a Queue is (§37):
- **Open:** it accepts offers.
- **Closing**, with a cause: it refuses offers, and takers drain the
  messages left. The take that empties it makes it Done.
- **Done**, with a cause: takes fail with the cause, and offers are
  refused.

Four constructors set what an offer does when the queue is full:

| Constructor | When the queue is full |
|---|---|
| `bounded(capacity)` | The offer retries until there is room (TxQueue.ts 371). |
| `dropping(capacity)` | The offer is refused (TxQueue.ts 463). |
| `sliding(capacity)` | The oldest message is dropped, and the offer is accepted (TxQueue.ts 511). |
| `unbounded()` | The queue is never full. Its capacity is `math.huge` (TxQueue.ts 419). |

`capacity` is a non-negative integer or `math.huge`, as Queue's is
(§112.6). Two of v4's edges stay: `sliding(0)` accepts each offer and
holds one message, and `dropping(0)` refuses every offer (`m13-queue.out`,
"TxQueue: dropping and sliding").

### 117.2 Offering and taking

| Function | Semantics |
|---|---|
| `offer(q, a)` | true if `a` went in. false if the queue isn't Open, or if it is a full dropping queue. On a full bounded queue, it retries (TxQueue.ts 556). |
| `offerAll(q, list)` | Offers each element in order, in one transaction, and succeeds with the list of the refused ones (TxQueue.ts 685). On a bounded queue, the whole call retries until every element fits at once, so a list longer than the capacity waits forever. On a queue that isn't Open, every element is refused. |
| `take(q)` | Takes the oldest message. Retries while the queue is empty (TxQueue.ts 795). |
| `poll(q)` | some of the oldest message, taken; none if the queue is empty or Done. Never waits (TxQueue.ts 852). |
| `peek(q)` | The oldest message, left in the queue. Retries while the queue is empty (TxQueue.ts 1299). |
| `takeAll(q)` | Takes every message, at least one. Retries while the queue is empty (TxQueue.ts 912). |
| `takeN(q, n)` | Retries until `n` messages are there, then takes them. If `n` is more than the capacity, it waits for as many as the capacity, and takes those (TxQueue.ts 971). |
| `takeBetween(q, min, max)` | Retries until `min` messages are there, then takes up to `max`. If `min` or `max` is 0 or less, or `min` is more than `max`, it succeeds at once with an empty list (TxQueue.ts 1129). |
| `size(q)`, `isEmpty(q)`, `isNonEmpty(q)` | The number of messages, and whether it is 0. They write the TxChunk (§116). |
| `isFull(q)` | Whether the size has reached the capacity; false when the capacity is `math.huge` (TxQueue.ts 1418). |

`takeN` and `takeBetween` normalize their counts as Queue's do (§37,
`Count.normalize`): a fraction rounds down, and NaN or a count that isn't
positive means 0. `takeN(q, 0)` succeeds with an empty list, and
`takeN(q, 1.7)` takes one message (`m13-queue.out`, "TxQueue: takeN").

**On a Closing queue,** a take that empties the queue makes it Done.
`takeAll` takes everything and makes it Done. `takeN` and `takeBetween`,
when fewer messages than their minimum are left, take those and make the
queue Done instead of retrying. `poll` and `clear` drain the same way
(`m13-queue.out`, "TxQueue: Closing and the bulk takes").

**On a Done queue,** `take`, `peek`, `takeAll`, `takeN` and
`takeBetween` fail with the queue's cause, and `poll` succeeds with none.

Waiting takers rerun in the order they began to wait, and the first one
takes (`m13-queue.out`, "TxQueue: two takers in order"). A transaction can
move a message between two queues atomically: it waits until the second
queue has room, and until then the message stays in the first ("atomic
move between queues").

### 117.3 Ending

| Function | Semantics |
|---|---|
| `fail(q, error)` | From Open only: drops every message, and makes the queue Done with `Cause.fail(error)`. true, or false if the queue wasn't Open (TxQueue.ts 1479). |
| `failCause(q, cause)` | From Open only: makes the queue Done with `cause` if it is empty, and Closing with `cause` otherwise. true, or false if it wasn't Open (TxQueue.ts 1580). |
| `finish(q)` | v4's `end`: `failCause(q, Cause.fail(Cause.Done()))` (TxQueue.ts 1693). Takers then fail with `Cause.Done()`, a pull's end (§99.3). |
| `interrupt(q)` | `failCause` with an interrupt by the current fiber (TxQueue.ts 1450). |
| `clear(q)` | Removes every message, and succeeds with them. It makes a Closing queue Done. On a Done queue, it succeeds with an empty list if the cause is a Done (`Pull.isDoneCause`), and fails with the cause otherwise (TxQueue.ts 1727). |
| `shutdown(q)` | In one transaction, runs `clear`, ignoring a failure, then `interrupt`. So the queue is Done with an interrupt, and every waiting taker fails with it. true if the queue was Open (TxQueue.ts 1778). |
| `isOpen(q)`, `isClosing(q)`, `isDone(q)` | The state (TxQueue.ts 1809, 1838, 1866). |
| `isShutdown(q)` | `isDone(q)` (TxQueue.ts 1894). |
| `awaitCompletion(q)` | Retries until the queue is Done, then succeeds, whatever the cause. Unlike `Queue.await`, it doesn't fail with the queue's error (TxQueue.ts 1921). |
| `isTxQueue(value)` | Whether `value` is a TxQueue (TxQueue.ts 309). |

v4's `fail` and `failCause` differ, and Leffect keeps the difference:
`fail` drops the messages at once, while `failCause` with the same cause
lets takers drain them first (`m13-queue.out`, "TxQueue: fail drops the
items", "TxQueue: failCause drains first").

`isTxEnqueue` and `isTxDequeue` are left out, as Queue's views are
(§121).
