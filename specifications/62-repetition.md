# Repeating and retrying

Part VII (M7) of the [Leffect specifications](README.md).

## 62. `repeat_`, `retry` and `schedule`

These Effect functions run a schedule. They follow 4.1.5's
`internal/schedule.ts`.

### 62.1 Names

`repeat`, `while` and `until` are Lua keywords. `Effect.repeat(...)` and
`eff:repeat(...)` are syntax errors on both runtimes, and so is the option
key in `{ while = f }`. Leffect adds a trailing underscore to each
(decision 94):

| v4 | Leffect |
|---|---|
| `Effect.repeat` | `Effect.repeat_`, and the method `eff:repeat_` |
| `Schedule.while` | `Schedule.while_` |
| the options `while` and `until` | `while_` and `until_` |

`repeatOrElse`, `retry`, `retryOrElse`, `schedule` and `scheduleFrom` keep
their v4 names.

The earlier renames used other words: `end` became `finish` (decision 56),
and `local` became `fresh` (§27.5). Here, three keywords meet in one API, and
no single word replaces `repeat` without changing its meaning, since
`recurs` is already a schedule. The underscore is one rule for all three, and
v4's own source names its function `while_`.

### 62.2 Where the code lives

`leffect.schedule` requires `leffect.effect`, for `sleep`, `catchAll`,
`forEach` and `provideService`. So `leffect.effect` can't require
`leffect.schedule` when it loads. It requires it on first use, as it does
`leffect.layer` (§27, decision 95). `Effect.repeat_` and the others are
defined in `leffect.effect`, so the `eff:` methods exist as soon as it loads,
and each delegates to `leffect.schedule`.

`leffect.duration` imports nothing from the runtime, so `leffect.effect` and
`leffect.clock` require it directly.

### 62.3 `repeat_`

`Effect.repeat_(self, scheduleOrOptions)` runs `self`, then feeds each
success value to the schedule as its input, until the schedule is done.

- **With a schedule:** it succeeds with the schedule's last output.
- **With options** (§62.6): it succeeds with `self`'s last value.

`repeatOrElse(self, schedule, orElse)` is the general form. Its structure
is v4's:
1. Build the stepper with `toStepWithMetadata(schedule)`. Its state belongs
   to this run.
2. Run `self`, with `CurrentMetadata` at its default, so `attempt = 0`.
3. Step the schedule with the value. If it continues, it has already slept.
   Run `self` again, with `CurrentMetadata` set to the step's metadata. Then
   go back to step 3.
4. When the schedule is done, succeed with its output.

A recoverable error from `self` or from the schedule stops the loop. The
result is then `orElse(err, meta)`. `meta` is the last step's metadata, or
nil when the first run failed. v4 passes an Option here, and Leffect has
none (§15). The M8 design makes it an Option, as in v4 (§70.2).
`repeat_` is `repeatOrElse` with `orElse = Effect.fail`.

Defects and interrupts aren't recoverable, so they end the loop and pass
through, as the typed catches do (§21).

### 62.4 `retry`

`Effect.retry(self, scheduleOrOptions)` runs `self`. On a recoverable error,
it feeds the error to the schedule as its input, and runs `self` again until
it succeeds or the schedule is done.

- It succeeds with `self`'s value.
- When the schedule is done, it fails with the last error.

`retryOrElse(self, policy, orElse)` is the general form. When the schedule
is done, it gives `orElse(lastError, output)`, where `output` is the
schedule's last output. Its structure is v4's:
- `loop` is `catchAll(suspend(provideService(self, CurrentMetadata, meta)),
  handler)`.
- `handler(err)` records `err`, steps the schedule with it, sleeps, sets
  `meta`, and runs `loop` again.
- When the step is done, `catchDone` calls `orElse`.

`retry` is `retryOrElse` with `orElse = function(err) return Effect.fail(err)
end`.

As with `catchAll`, only recoverable errors are retried. Defects and
interrupts end the retry at once (invariant 36).

### 62.5 `schedule` and `scheduleFrom`

`Effect.scheduleFrom(self, initial, schedule)` steps the schedule first, with
`initial` as its input. Each time the step continues, it has already slept,
and it runs `self`. Each success value is the next input. It succeeds with
the schedule's last output.

`Effect.schedule(self, schedule)` is `scheduleFrom(self, nil, schedule)`. So
`self` runs only after the first delay, which `repeat_` doesn't wait for.

Both provide `CurrentMetadata` with each step's metadata, as `repeat_` does.

### 62.6 Options

`repeat_` and `retry` accept an options table instead of a schedule. It
builds a schedule as v4's `buildFromOptions` does:
1. Start from `passthrough(options.schedule)`, or `passthrough(forever)`.
2. `while_`: continue while `options.while_(input)` is true. It may return
   an effect of a boolean.
3. `until_`: continue until `options.until_(input)` is true. The same.
4. `times`: continue while `attempt <= options.times`.

For `repeat_`, the input is the success value. For `retry`, it is the error.
`passthrough` makes the output the input, so `repeat_` with options succeeds
with `self`'s last value.

The argument is a schedule when `Schedule.isSchedule` is true. Otherwise it
must be a table, or the call raises.

v4 also accepts a function, called with the identity, that returns a
schedule. It exists for TypeScript's type inference, and Leffect leaves it
out (decision 96).

### 62.7 The stack

The run loop never recurses (§3), and each turn of `repeat_`'s or `retry`'s
loop returns its next effect from a handler that has already been popped. So
a thousand attempts use the same stack depth as one (invariant 34).
