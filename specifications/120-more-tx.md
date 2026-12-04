# Tx modules below the cut line, and left out

Part XIII (M13) of the [Leffect specifications](README.md).

## 120. Below the cut line

121 names in four groups (§112.2). The user kept all four. The build
does them after the core, in this order (§123). The semantics follow v4: each row cites its line.
`m13-more.out` covers groups A to C, and `m13-txhash.out` covers group D
(§122).

### 120.1 Group A: TxPubSub (18)

A TxPubSub publishes each message to one TxQueue per subscriber
(TxPubSub.ts). It holds the list of subscriber queues and a shutdown
flag in TxRefs. It also keeps a strategy and a capacity, which each new
subscriber queue gets.

| Function | Semantics |
|---|---|
| `bounded(capacity)`, `dropping(capacity)`, `sliding(capacity)`, `unbounded()` | A new TxPubSub whose subscriber queues have that strategy and capacity (TxPubSub.ts 131 to 241). |
| `capacity(p)` | The capacity: a number, not an effect, as in v4 (TxPubSub.ts 272). |
| `size(p)` | The size of the fullest subscriber queue; 0 with no subscriber (TxPubSub.ts 302). |
| `isEmpty(p)`, `isNonEmpty(p)` | Whether `size` is 0 (TxPubSub.ts 333, 363). |
| `isFull(p)` | Whether a subscriber queue is full; false when the capacity is `math.huge` (TxPubSub.ts 385). |
| `isShutdown(p)` | The flag (TxPubSub.ts 417). |
| `publish(p, a)` | Offers `a` to every subscriber queue, in one transaction (TxPubSub.ts 458). true if every queue accepted it, and false after a shutdown. With no subscriber, true. A full bounded queue makes the whole publish retry, so it waits until every queue has room. |
| `publishAll(p, list)` | Publishes each element in order, in one transaction. true if every publish gave true (TxPubSub.ts 591). |
| `subscribe(p)` | A new subscriber TxQueue, which gets each message published after it subscribed. Needs a Scope, whose close releases the subscriber (TxPubSub.ts 715). |
| `acquireSubscriber(p)`, `releaseSubscriber(p, queue)` | The two halves of `subscribe`, to call inside a transaction. Releasing removes the queue from the list, and shuts it down (TxPubSub.ts 740, 774). |
| `shutdown(p)` | Sets the flag and shuts down every subscriber queue, the first time (TxPubSub.ts 887). |
| `awaitShutdown(p)` | Retries until the flag is set (TxPubSub.ts 923). |
| `isTxPubSub(value)` | Whether `value` is a TxPubSub (TxPubSub.ts 950). |

Two of v4's edges stay (`m13-more.out`):
- `subscribe` after `shutdown` succeeds with an open queue, which gets
  nothing ("TxPubSub: shutdown").
- A dropping publish that some queues refuse gives false, though the
  queues with room got the message ("TxPubSub: dropping and sliding").

### 120.2 Group A: TxSubscriptionRef (11)

A TxSubscriptionRef is a TxRef with an unbounded TxPubSub. Each change
sets the value and publishes the new value, in one transaction
(TxSubscriptionRef.ts).

Its functions are `make(value)`, `get`, `set`, `update`, `modify`, whose
`f` returns two values (§112.6), `getAndSet`, `getAndUpdate`,
`updateAndGet` and `isTxSubscriptionRef` (TxSubscriptionRef.ts 123 to
710, 904). Two more read the changes:
- `changes(r)` subscribes, offers the current value to the new queue,
  and succeeds with the queue, all in one transaction. It needs a Scope
  (TxSubscriptionRef.ts 822).
- `changesStream(r)` is a stream of the current value, then each change.
  It is `changes` under `Stream.unwrap`, then `Stream.fromEffectRepeat`
  of a take, so the stream's end releases the subscriber
  (TxSubscriptionRef.ts 870).

Setting the value already there publishes it again: nothing is
deduplicated (`m13-more.out`, "TxSubscriptionRef: changes").

### 120.3 Group B: TxReentrantLock (16)

A TxReentrantLock is a read-write lock that a fiber can take again while
it holds it (TxReentrantLock.ts). Its state, in a TxRef, holds a HashMap
from each reading fiber's id to its count of read locks, and the
writer's id and count, as v4's does (decision 193). Each change makes a
new state, with the HashMap that `HashMap.set` or `HashMap.remove`
returns (§118).

| Function | Semantics |
|---|---|
| `make()` | A new lock, free (TxReentrantLock.ts 115). |
| `acquireRead(l)` | Retries while another fiber holds the write lock. Adds a read lock for the fiber, and succeeds with the fiber's read count (TxReentrantLock.ts 152). |
| `acquireWrite(l)` | Retries while another fiber holds the write lock or a read lock. Adds a write lock for the fiber, and succeeds with its count. A fiber that holds only read locks can take the write lock (TxReentrantLock.ts 209). |
| `releaseRead(l)`, `releaseWrite(l)` | Removes one of the fiber's locks, and succeeds with the count left. 0 if the fiber held none, which changes nothing (TxReentrantLock.ts 306, 367). |
| `readLock(l)`, `writeLock(l)` | Acquires, interruptibly, and releases when the scope closes. The release is for the fiber that acquired, whichever fiber closes the scope. Needs a Scope (TxReentrantLock.ts 400, 439). |
| `withReadLock(l, effect)`, `withWriteLock(l, effect)` | Acquires, interruptibly, then runs `effect`, and releases however it ends (TxReentrantLock.ts 486, 567). |
| `withLock(l, effect)` | `withWriteLock` (TxReentrantLock.ts 652). |
| `readLocks(l)` | The read locks of every fiber, added up (TxReentrantLock.ts 740). |
| `writeLocks(l)` | The writer's count, or 0 (TxReentrantLock.ts 770). |
| `locked(l)`, `readLocked(l)`, `writeLocked(l)` | Whether any lock, any read lock, or the write lock is held (TxReentrantLock.ts 796 to 848). |
| `isTxReentrantLock(value)` | Whether `value` is a TxReentrantLock (TxReentrantLock.ts 875). |

In `m13-more.out`, a fiber that holds two write locks takes a read lock
too ("TxReentrantLock: writes"). Another fiber's read waits until both
write locks are released.

### 120.4 Group C: TxPriorityQueue (18)

A TxPriorityQueue keeps its elements sorted, in a TxRef
(TxPriorityQueue.ts). v4 takes an `Order`. Leffect has no Order module,
so it takes an order function, which is what a v4 Order is:
`order(a, b)` returns a negative number when `a` comes first, 0 when the
two tie, and a positive number when `b` comes first (decision 192).

Ties keep their arrival order: an element goes after the elements it
ties with (`mergeSorted`, TxPriorityQueue.ts 97). `fromIterable` and
`offerAll` first sort their input stably, as v4's `Array.prototype.sort`
does. Lua's `table.sort` isn't stable, so Leffect uses a sort of its own
(`m13-more.out`, "TxPriorityQueue: equal priorities keep their order").

| Function | Semantics |
|---|---|
| `empty(order)` | A new empty queue (TxPriorityQueue.ts 145). |
| `fromIterable(order, list)` | A new queue with the elements of `list` (TxPriorityQueue.ts 175). |
| `make(order, ...)` | A new queue with the arguments after `order`. v4's `make(order)(...elements)` is curried (TxPriorityQueue.ts 209). |
| `size(q)`, `isEmpty(q)`, `isNonEmpty(q)` | The number of elements, and whether it is 0. Reads only (TxPriorityQueue.ts 232 to 276). |
| `peek(q)` | The first element, left in the queue. Retries while the queue is empty (TxPriorityQueue.ts 303). |
| `peekOption(q)` | some of the first element, or none (TxPriorityQueue.ts 338). |
| `offer(q, a)`, `offerAll(q, list)` | Adds the elements in their places (TxPriorityQueue.ts 363, 437). |
| `take(q)` | Takes the first element. Retries while the queue is empty (TxPriorityQueue.ts 510). |
| `takeOption(q)` | some of the first element, taken, or none (TxPriorityQueue.ts 567). |
| `takeAll(q)`, `takeUpTo(q, n)` | Takes every element, or the first `n`, and succeeds with them in order. Never waits. `n` rounds down (TxPriorityQueue.ts 541, 596). |
| `removeIf(q, predicate)`, `retainIf(q, predicate)` | Removes the elements that pass, or that fail (TxPriorityQueue.ts 673, 745). |
| `toArray(q)` | The elements in order, as a list (TxPriorityQueue.ts 816). |
| `isTxPriorityQueue(value)` | Whether `value` is a TxPriorityQueue (TxPriorityQueue.ts 839). |

Its public fields are `ref`, the TxRef of its sorted list with `n`, and
`ord`, the order function (§112.6). `fromIterable` and `offerAll` read
their lists at the call, and `toArray`, `takeAll` and `takeUpTo` give
new lists (`m13-pq.out`, "when arguments are read"). `retainIf` calls
`predicate(a, i)` with each element's position, from 1, because v4's
passes its predicate to `Chunk.filter`, which adds the index. `removeIf`
calls `predicate(a)` (`m13-pq2.out`).

**Versions follow v4's Chunks.** v4's empty Chunk is one shared value,
and `drop` of 0 or less returns its Chunk. So `ref.version` stays when
a write leaves an empty queue empty, as `takeAll`, `takeOption` and
`takeUpTo` on an empty queue do, and when `takeUpTo` takes 0 or less.
Every other write makes a new list and grows the version, even when no
element changes: `offerAll` of nothing on a non-empty queue, a
`removeIf` that removes nothing, a `retainIf` that keeps everything.
Leffect keeps one shared empty list, which no function changes
(`m13-pq.out`, "TxPriorityQueue: versions"). `takeUpTo`'s `n` follows
v4's `Count.normalize`: NaN and counts of 0 or less take nothing, and
`math.huge` takes everything ("counts").

### 120.5 Group D: TxHashMap (36)

A TxHashMap holds a HashMap in a TxRef, its public field `ref`
(TxHashMap.ts 87). A HashMap never changes once made (§118), so each
change writes a new map, which shares its structure with the old one, as
in v4. A read is a `TxRef.get`, and a change is a `TxRef.update` or a
`TxRef.set`. The functions that read and then write run in one
transaction.

| Function | Semantics |
|---|---|
| `empty()`, `make(...)`, `fromIterable(list)` | An effect that succeeds with a new TxHashMap: empty, with the pairs given as arguments, or with the pairs in `list` (TxHashMap.ts 262, 299, 343). `fromIterable` builds its map at the call, and `make` when it runs, as in v4. |
| `get(m, key)`, `has(m, key)` | `some(value)` or `none()`, and whether the key is there (TxHashMap.ts 382, 608). |
| `getHash(m, key, hash)`, `hasHash(m, key, hash)` | The same, with the caller's hash (§118.2) (TxHashMap.ts 2027, 2180). |
| `set(m, key, value)` | Writes `HashMap.set` of the map (TxHashMap.ts 491). |
| `remove(m, key)` | Removes the key, and succeeds with true. If the key is missing, it writes nothing, and succeeds with false (TxHashMap.ts 718). |
| `clear(m)` | Writes a new empty map (TxHashMap.ts 848). |
| `size(m)`, `isEmpty(m)`, `isNonEmpty(m)` | The map's size, and whether it is 0. They only read (TxHashMap.ts 883 to 949). |
| `modify(m, key, f)` | If the key is there, writes the value `f(value)`, and succeeds with `some` of the old value. Otherwise it writes nothing, and succeeds with `none()` (TxHashMap.ts 1001). |
| `modifyAt(m, key, f)` | `f` gets the key's Option. `some(v)` writes `v`. `none()` removes the key if it is there, and otherwise writes nothing (TxHashMap.ts 1166). |
| `keys(m)`, `values(m)`, `entries(m)`, `toValues(m)`, `toEntries(m)` | Lists with `n`, as HashMap's (TxHashMap.ts 1319, 1359, 1390, 4043, 4001). |
| `snapshot(m)` | The map itself (TxHashMap.ts 1435). |
| `union(m, other)` | Writes the union of the map with `other`, a HashMap, whose values win (TxHashMap.ts 1485). |
| `removeMany(m, keys)`, `setMany(m, entries)` | Writes the map without the keys, or with the pairs set. Each copies its list at the call, as v4's `Array.from` does (TxHashMap.ts 1635, 1803). |
| `map(m, f)`, `filter(m, predicate)`, `filterMap(m, f)`, `compact(m)` | In one transaction, a new TxHashMap of HashMap's function applied to the map. `m` doesn't change (TxHashMap.ts 2346, 2510, 2949, 3960). |
| `reduce(m, zero, f)`, `hasBy(m, predicate)`, `findFirst(m, predicate)`, `some(m, predicate)`, `every(m, predicate)` | HashMap's functions, applied to the map (TxHashMap.ts 2783, 3127, 3260, 3389, 3523). |
| `forEach(m, f)` | `f(value, key)` returns an effect. Runs these effects one at a time, in order (TxHashMap.ts 3650). |
| `flatMap(m, f)` | `f(value, key)` returns an effect of a TxHashMap. In one transaction, it makes an empty TxHashMap. Then, for each entry in order, it runs `f`, and sets the entries of `f`'s TxHashMap into the new one. It succeeds with the new TxHashMap (TxHashMap.ts 3785). |
| `isTxHashMap(value)` | Whether `value` is a TxHashMap (TxHashMap.ts 1979). |

Three points follow from v4's code (`m13-txhash.out`):
- **Versions follow HashMap's sameness** (§118.2). A `set` of the same
  value writes the same map: the version stays, but the commit wakes the
  waiters (§113.3). A `remove` or `modify` of a missing key writes
  nothing, and wakes no one. `clear` writes a new empty map, so the
  version grows even when the map was empty ("versions of set", "basics",
  "a waiter woken by a same-value set, not by size").
- **Reads only read.** `size`, `isEmpty` and `isNonEmpty` are
  `TxRef.get` calls, so they wake no one. TxChunk's are writes
  (decision 194).
- **`forEach` makes no transaction of its own.** v4 doesn't wrap it in
  `Effect.tx`. Outside a boundary, its read is a transaction, and the
  effects of `f` run after it, outside any transaction. Inside a
  boundary, they join the transaction, so a failure rolls back their
  writes ("forEach outside and inside a transaction").

`fromIterable` reads its list at the call, and so do `removeMany` and
`setMany`. `make` reads its pairs when it runs ("when arguments are
read").

### 120.6 Group D: TxHashSet (22)

A TxHashSet holds a HashSet in a TxRef, its public field `ref`
(TxHashSet.ts 91).

| Function | Semantics |
|---|---|
| `empty()`, `make(...)`, `fromIterable(list)`, `fromHashSet(set)` | An effect that succeeds with a new TxHashSet: empty, with the arguments, with the elements of `list`, or with the HashSet `set` (TxHashSet.ts 185, 217, 252, 288). `fromIterable` builds its set at the call. |
| `add(s, v)` | Writes `HashSet.add` of the set (TxHashSet.ts 353). |
| `remove(s, v)` | Removes `v`, and succeeds with true. If `v` is missing, it writes nothing, and succeeds with false (TxHashSet.ts 453). |
| `has(s, v)`, `size(s)`, `isEmpty(s)`, `isNonEmpty(s)` | Reads of the set (TxHashSet.ts 567, 681, 710, 740). |
| `clear(s)` | Writes a new empty set (TxHashSet.ts 771). |
| `union(s, that)`, `intersection(s, that)`, `difference(s, that)` | In one transaction, reads both TxHashSets, and succeeds with a new TxHashSet of the result. Neither changes (TxHashSet.ts 797, 888, 979). |
| `isSubset(s, that)` | Whether `that` has every element of `s`, read in one transaction (TxHashSet.ts 1072). |
| `some(s, predicate)`, `every(s, predicate)`, `reduce(s, zero, f)` | HashSet's functions, applied to the set (TxHashSet.ts 1162, 1249, 1574). |
| `map(s, f)`, `filter(s, predicate)` | In one transaction, a new TxHashSet of HashSet's function applied to the set (TxHashSet.ts 1339, 1431). |
| `toHashSet(s)` | The set itself (TxHashSet.ts 1667). |
| `isTxHashSet(value)` | Whether `value` is a TxHashSet (TxHashSet.ts 320). |

As in TxHashMap, an `add` of an element already there writes the same
set: the version stays, and the waiters wake. A `remove` of a missing
element writes nothing. `clear` always grows the version
(`m13-txhash.out`, "TxHashSet: basics", "a waiter woken by adding an
existing value").

TxHashMap's `union` changes the TxHashMap with a HashMap. TxHashSet's
`union` reads two TxHashSets and makes a third. Both are v4's.

## 121. Left out

| Names | Why |
|---|---|
| `TxQueue.isTxEnqueue`, `isTxDequeue` | TypeScript views, as Queue's `isEnqueue` and `isDequeue` are (§14). |

These are left out too, as in earlier Parts:
- the data-last and curried forms, such as `withPermit(s)(effect)` and
  `make(order)(...)`; Leffect has no `pipe` (decision 123);
- `toJSON`, `toString` and Node's inspect hook, which have no Lua
  counterpart (§58). HashMap and HashSet keep their text, through
  `__tostring` (§118.5, §119);
- `pipe`, and the iterator protocol of HashMap and HashSet, which lists
  replace (§118.3).

Schema's `HashMap` and `HashSet` leaves stay out (§95). M13 brings the
modules, not their schemas, which can come on their own when asked for.

v4's types `TransactionMeta`, `TransactionRetryReason`, `TxQueue.State`,
`TxQueueState`, `TxEnqueue` and `TxDequeue` become LuaLS annotations. So
do `HashMap.UpdateFn`, the `Key`, `Value` and `Entry` helpers of HashMap
and TxHashMap, and the `Value` helpers of HashSet and TxHashSet.
