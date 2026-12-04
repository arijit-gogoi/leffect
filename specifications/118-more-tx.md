# Tx modules below the cut line, and left out

Part XIII (M13) of the [Leffect specifications](README.md).

## 118. Below the cut line

63 names in three groups (§112.2). The build does them after the core,
in this order (§121). The semantics follow v4: each row cites its line,
and `m13-more.out` covers each group (§120).

### 118.1 Group A: TxPubSub (18)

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

### 118.2 Group A: TxSubscriptionRef (11)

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

### 118.3 Group B: TxReentrantLock (16)

A TxReentrantLock is a read-write lock that a fiber can take again while
it holds it (TxReentrantLock.ts). Its state, in a TxRef, counts each
fiber's read locks, by fiber id, and holds the writer's id and count. v4
keeps the read counts in a HashMap. Leffect keeps them in a plain table,
and copies it on each change (decision 193).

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

### 118.4 Group C: TxPriorityQueue (18)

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

## 119. Left out

| Names | Why |
|---|---|
| TxHashMap (36) and TxHashSet (22) | They hold v4's HashMap and HashSet, persistent hash maps that share structure, and Leffect has neither. Some of their functions take or return one: `snapshot`, `union`, `fromHashSet` and `toHashSet`. They wait for those modules (§15, decision 180). |
| `TxQueue.isTxEnqueue`, `isTxDequeue` | TypeScript views, as Queue's `isEnqueue` and `isDequeue` are (§14). |

These are left out too, as in earlier Parts:
- the data-last and curried forms, such as `withPermit(s)(effect)` and
  `make(order)(...)`; Leffect has no `pipe` (decision 123);
- `toJSON`, `toString` and Node's inspect hook, which have no Lua
  counterpart (§58).

v4's types `TransactionMeta`, `TransactionRetryReason`, `TxQueue.State`,
`TxQueueState`, `TxEnqueue` and `TxDequeue` become LuaLS annotations.
