# HashMap and HashSet

Part XIII (M13) of the [Leffect specifications](README.md).

## 118. HashMap

`leffect.hashmap`, exported as `HashMap`, follows 4.1.5's `HashMap.ts`
and `internal/hashMap.ts`. A HashMap is an immutable map. Its keys
compare with `Equal.equals` and hash with `Hash.hash` (§44). Each change
returns a new map, which shares most of its structure with the old one.
The user asked for HashMap and HashSet in M13, so that TxHashMap and
TxHashSet can hold them, as in v4 (§120.5, §120.6, decision 195).

HashMap and HashSet are data, not effects, as Option and Result are
(§66.1). They need Equal, Hash, Option, Result and `leffect.format`, and
nothing from the runtime. The ground truth is `m13-hashmap.out`,
`m13-hashmap2.out` and `m13-hashmap3.out` (§122).

### 118.1 The trie

A HashMap is v4's hash array mapped trie (internal/hashMap.ts), written
without bitwise operators (CLAUDE.md, decision 196):
- **The hash.** A key's hash is `Hash.hash(key)`, a whole number from 0
  to 2^31 − 2 (§46.1).
- **Fragments.** Level d of the trie, from 0, branches on the fragment
  `fmod(floor(h / 32^d), 32)` of the key's hash `h`: 5 bits, the low bits
  first, as v4's `(hash >>> shift) & 31` (internal/hashMap.ts 58). The
  arithmetic is exact, because every hash is below 2^31. Two different
  hashes differ in a fragment by level 6.
- **Nodes.** A leaf holds one entry. A bucket holds the entries whose
  keys have the same hash, in the order they arrived. A branch holds up
  to 32 children, one for each fragment, and a count. v4 has two kinds of
  branch: one packs its children with a bitmap and a popcount, and one
  has 32 slots. Leffect keeps only the slots, so it needs no popcount.
  But each branch records which of v4's kinds it stands for, and a new
  branch replaces it where v4 changes kinds: when a packed branch grows
  past 16 children, and when a 32-slot branch shrinks below 8. The
  replaced branch keeps its children. So a map that shares the branch
  sees the same edits as in v4 (§118.4). Otherwise the kinds aren't
  observable.
- **Changes copy the path.** A change copies the nodes from the root to
  the entry, and shares every other node with the old map. A bucket left
  with one entry becomes a leaf, and a branch left with one leaf becomes
  that leaf, as in v4.

**Order.** Each function that visits the entries visits them in the
trie's order, as v4's iterator does (internal/hashMap.ts 780). A branch
visits its children by ascending fragment, and a bucket visits its
entries in arrival order. So the order depends only on the keys' hashes
and, among keys with the same hash, on the order they arrived. It is the
same on both runtimes, because each key's hash is (§46.1).

v4's hashes differ from Leffect's (§14), so a map of strings or numbers
visits its keys in another order than v4's. A key whose `__hash` returns
a whole number from 0 to 2^31 − 2 has that number as its hash (§46.2),
and so does a v4 key whose `[Hash.symbol]` returns it. So such keys
visit in v4's order. In `m13-hashmap.out`, "order: hashes by 5-bit
fragments, low bits first", keys with the hashes 33, 1, 0, 32, 2, 1024,
31, 1056, 65, 2147483646 and 2^30 visit as 0, 2^30, 1024, 32, 1056, 1,
33, 65, 2, 2147483646, 31, in whatever order they were inserted.

### 118.2 Keys, values and sameness

- **Keys** compare with `Equal.equals`, after their hashes (§45). So `1`
  and `1.0` are one key, and so are `0` and `-0.0`. NaN is a key that
  finds itself. A plain table compares structurally (§44.2). A key must
  not change after it goes in, because its hash is cached (§44.4), as in
  v4.
- **nil** is a key and a value like any other (§112.6). v4's `undefined`
  and `null` are both nil.
- **The same value.** A `set` whose key is there and whose value is the
  same returns the map itself (internal/hashMap.ts 251). "The same" is
  decision 184's rule: `rawequal`, except that NaN is the same as NaN,
  and 0 and −0.0 differ. An equal value that isn't the same makes a new
  map. A `remove` or `modify` of a missing key also returns the map
  itself. The rule is one private function of `equal.lua`, which the
  commit (§113.3) and HashMap share (decision 199).
- **Which key stays.** A `set` that changes an entry's value stores the
  key it was given, which equals the old one. A `set` with the same value
  keeps the old key. In mutation mode, one more rule applies (§118.4).
- **Fresh empty maps.** `empty()`, and a `remove` of the last key outside
  mutation mode, make a new map each time, as v4's do
  (internal/hashMap.ts 911). So `TxHashMap.clear` changes the version
  even when the map was empty (§120.5).
- **Explicit hashes.** `getHash`, `hasHash` and `modifyHash` take the
  key's hash from the caller. It goes through `Hash.number`, as a
  `__hash` result does (§46.2), so both the number that a key's `__hash`
  returns and `Hash.hash(key)` find the key (decision 200). v4 truncates
  the number to 32 bits (`hash | 0`). A wrong hash finds nothing, and a
  `modifyHash` with a wrong hash adds a second entry for the key
  (`m13-hashmap.out`, "modify, modifyAt, modifyHash").

### 118.3 Functions

An entry is a pair: a list `{ key, value }`, read by position (§99.7).

| Function | Semantics |
|---|---|
| `empty()` | A new empty map (HashMap.ts 291). |
| `make(...)` | A map of the pairs given as arguments. A later pair with an equal key replaces the earlier value (HashMap.ts 308). |
| `fromIterable(list)` | A map of the pairs in `list` (HashMap.ts 331). |
| `isHashMap(value)` | Whether `value` is a HashMap (HashMap.ts 231). |
| `size(m)`, `isEmpty(m)` | The number of entries, and whether it is 0 (HashMap.ts 1081, 352). |
| `get(m, key)` | `some(value)`, or `none()` (HashMap.ts 376). |
| `getHash(m, key, hash)` | `get`, with the caller's hash (HashMap.ts 454). |
| `getUnsafe(m, key)` | The value. If the key is missing, it raises "HashMap.getUnsafe: key not found: " and the key, at level 0 (HashMap.ts 556). A string key is printed as it is, and any other key as `leffect.format` prints it (§66.4). v4 prints `String(key)` (decision 203). |
| `has(m, key)`, `hasHash(m, key, hash)` | Whether the key is there (HashMap.ts 660, 738). |
| `hasBy(m, predicate)` | Whether `predicate(value, key)` is truthy for an entry (HashMap.ts 822). |
| `set(m, key, value)` | A map with `key` set to `value` (HashMap.ts 884). |
| `remove(m, key)` | A map without `key` (HashMap.ts 1636). |
| `removeMany(m, keys)` | Removes each key of the list `keys`, in order (HashMap.ts 1697). |
| `setMany(m, entries)` | Sets each pair of the list `entries`, in order (HashMap.ts 1758). |
| `modify(m, key, f)` | Sets the key's value to `f(value)`. If the key is missing, it returns the map itself, and `f` isn't called (HashMap.ts 1494). |
| `modifyAt(m, key, f)` | `f` gets `get(m, key)` and returns an Option. `some(v)` sets the key to `v`. `none()` removes the key, or returns the map itself if the key is missing (HashMap.ts 1256). |
| `modifyHash(m, key, hash, f)` | `modifyAt`, with the caller's hash (HashMap.ts 1368). |
| `union(m, that)` | Sets each entry of `that` into `m`, in `that`'s order, so `that`'s values win (HashMap.ts 1562). |
| `keys(m)`, `values(m)` | A list of the keys, or of the values, with `n` (HashMap.ts 945, 963). |
| `entries(m)` | A list of the pairs, with `n` (HashMap.ts 1026). |
| `toValues(m)`, `toEntries(m)` | The same as `values` and `entries` (HashMap.ts 994, 1060). |
| `forEach(m, f)` | Calls `f(value, key)` for each entry (HashMap.ts 1970). |
| `reduce(m, zero, f)` | Folds `f(accumulator, value, key)` over the entries, from `zero` (HashMap.ts 2035). |
| `map(m, f)` | A new map with the same keys, and the values `f(value, key)` (HashMap.ts 1822). |
| `flatMap(m, f)` | `f(value, key)` returns a map. The union of those maps, in order, so a later map's values win (HashMap.ts 1891). |
| `filter(m, predicate)` | A new map of the entries for which `predicate(value, key)` is truthy (HashMap.ts 2090). |
| `filterMap(m, f)` | `f(value, key)` returns a Result. A new map of the success values. A failure drops its entry (HashMap.ts 2179). |
| `compact(m)` | The values are Options. A new map of the values inside the `some`s. A `none()` drops its entry (HashMap.ts 2154). |
| `findFirst(m, predicate)` | `some({ key, value })` for the first entry whose `predicate(value, key)` is truthy, or `none()` (HashMap.ts 2247). |
| `some(m, predicate)`, `every(m, predicate)` | Whether `predicate(value, key)` is truthy for an entry, or for every entry. `every` of an empty map is true (HashMap.ts 2304, 2363). |
| `beginMutation(m)`, `endMutation(m)`, `mutate(m, f)` | Mutation mode (§118.4) (HashMap.ts 1114, 1143, 1171). |

Each function visits the entries in the trie's order (§118.1). `map`,
`flatMap`, `filter`, `filterMap` and `compact` build their maps from an
empty map, as v4's do.

**Lists, not iterators.** v4's `keys`, `values` and `entries` return
iterators, and a v4 map is iterable. Lua has no iterable protocol
(decision 170). A generic `for` also stops at the first nil, and here a
key or a value may be nil. So these functions return lists with `n`, and
`toValues` and `toEntries` give the same lists (decision 197). `__pairs`
and `__len` aren't used, because LuaJIT ignores both.

**`size` is a function.** A v4 map also has a property `size`. In
Leffect, `size` is a function and a method, and the map's fields are
private (§33.5).

### 118.4 Mutation

v4 can change a map in place, to build it without a copy per step
(HashMap.ts 1114):
- `beginMutation(m)` returns a new map in mutation mode, with `m`'s
  entries. `m` doesn't change.
- While a map is in mutation mode, `set`, `remove`, `modify`, `modifyAt`,
  `modifyHash`, `union`, `removeMany` and `setMany` change it in place,
  and return it. The functions that build from an empty map, such as
  `map` and `filter`, still return a new map that isn't in mutation mode.
- `endMutation(m)` ends the mode, and returns `m`. Later changes return
  new maps again.
- `mutate(m, f)` calls `f` with `beginMutation(m)`, then returns
  `endMutation` of that map.

Leffect ports v4's edit tokens (internal/hashMap.ts 132, decision 198).
Each `beginMutation` makes a new token. Each node records the token of
the mutation that made it, or none. A change in mutation mode edits in
place only the nodes that carry the map's token, and copies the others.
So a map that shares a node from before the mutation never sees the
change. Two of v4's edges follow from this, and stay (`m13-hashmap.out`,
`m13-hashmap2.out`):
- **The key of a new leaf.** A leaf made by the same mutation keeps its
  old key when its value changes. A leaf made before the mutation takes
  the new key, as outside a mutation. An entry in a bucket takes the new
  key whenever its value changes ("set with an equal key: which key
  stays", "keys in one mutation: leaves and collision buckets").
- **Shared nodes.** A map made by `beginMutation` of a map in mutation
  mode shares the nodes that the first map's mutation made, and sees its
  later edits to them ("beginMutation of a map in mutation mode shares
  its nodes"). Once the first map replaces a shared branch (§118.1), the
  second map no longer sees its edits to that branch, but still sees its
  edits to the nodes below it (`m13-hashmap3.out`).

A map's hash is cached when the map is first hashed (§44.4). A map in
mutation mode that is hashed or compared, and then changed, keeps its
old hash, as in v4 ("a map in mutation mode, hashed then changed").

### 118.5 Equality, hash, text and methods

- **Equality** (`__equals`, internal/hashMap.ts 860). Two maps are equal
  when they have the same size, and each key of one maps, in the other,
  to an equal value. A HashMap never equals a HashSet or a plain table.
- **Hash** (`__hash`, internal/hashMap.ts 877). It combines
  `Hash.string("HashMap")` with the sum, mod P, of
  `Hash.combine(Hash.hash(key), Hash.hash(value))` over the entries. The
  sum doesn't depend on the order of the entries or on the shape of the
  trie. So equal maps hash alike, however they were built
  (`m13-hashmap2.out`, "one key set, two histories"). v4 combines the
  entries with `^`, for the same reason. No node caches a hash: Hash
  caches the map's own (§44.4, decision 202).
- **Text.** `tostring(m)` gives `HashMap([["a",1],["b",[2]]])`: the
  entries in order, through `leffect.format`, as v4's `toString`
  (internal/hashMap.ts 885). An empty map gives `HashMap([])`.
- **Methods.** Each function that takes the map first is also a method:
  `m:get(key)`, `m:set(key, value)`, `m:size()`. Constructors and
  `isHashMap` aren't methods (§66.6).
- **Checks.** A function raises at level 2, with its name, when an
  argument has the wrong kind: a map that isn't a HashMap, a list or a
  pair that isn't a table, a function that isn't a function, or a hash
  that isn't a number.

## 119. HashSet

`leffect.hashset`, exported as `HashSet`, follows 4.1.5's `HashSet.ts`
and `internal/hashSet.ts`. A HashSet is a HashMap from each element to
`true` (internal/hashSet.ts 55). So elements compare, hash and visit in
the order that HashMap keys do (§118.1, §118.2).

| Function | Semantics |
|---|---|
| `empty()` | A new empty set (HashSet.ts 132). |
| `make(...)`, `fromIterable(list)` | A set of the arguments, or of the elements of `list` (HashSet.ts 153, 176). |
| `isHashSet(value)` | Whether `value` is a HashSet (HashSet.ts 198). |
| `add(s, v)` | A set with `v`. If `v` is there, the set itself (HashSet.ts 266). |
| `remove(s, v)` | A set without `v`. If `v` isn't there, the set itself (HashSet.ts 456). |
| `has(s, v)` | Whether `v` is there (HashSet.ts 355). |
| `size(s)`, `isEmpty(s)` | The number of elements, and whether it is 0 (HashSet.ts 529, 548). |
| `union(s, that)` | The elements of both. It is always a new set, even when `that` adds nothing (HashSet.ts 565). |
| `intersection(s, that)` | The elements of `s` that `that` has, added in `s`'s order (HashSet.ts 618). |
| `difference(s, that)` | The elements of `s` that `that` doesn't have (HashSet.ts 671). |
| `isSubset(s, that)` | Whether `that` has every element of `s` (HashSet.ts 731). |
| `map(s, f)` | A set of the values `f(v)`. Equal values become one element (HashSet.ts 806). |
| `filter(s, predicate)` | A set of the elements for which `predicate(v)` is truthy (HashSet.ts 875). |
| `some(s, predicate)`, `every(s, predicate)` | Whether `predicate(v)` is truthy for an element, or for every element (HashSet.ts 971, 1039). |
| `reduce(s, zero, f)` | Folds `f(accumulator, v)` over the elements, from `zero` (HashSet.ts 1103). |
| `toValues(s)` | A list of the elements, with `n`. Not in v4 (decision 197). |

- **Listing.** A v4 set is iterable, and that is how a v4 program lists
  its elements: v4's HashSet has no function for it. Leffect adds
  `toValues`, named after HashMap's (decision 197).
- **Equality and hash** (internal/hashSet.ts 29, 32). Two sets are equal
  when they have the same size, and one has every element of the other.
  The hash combines `Hash.string("HashSet")` with the hash of the set's
  map. A HashSet never equals a HashMap.
- **Text.** `tostring(s)` gives `HashSet([1,"b"])`, and an empty set
  `HashSet([])` (internal/hashSet.ts 38).
- **Methods.** Each function that takes the set first is also a method:
  `s:add(v)`, `s:has(v)`. HashSet has no mutation mode, as in v4.

In `m13-hashmap.out`, "HashSet collisions and equality", the
intersection of a set made from K3 then K1 with a set that holds K1, K2
and K3 under one hash lists K3, then K1: the first set's order.
