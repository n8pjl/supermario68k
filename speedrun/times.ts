// Durations, and the way they are shown and written down.
//
// A run is measured with performance.now(), which is monotonic - a wall clock
// can step backwards mid-run and take the elapsed time with it. Everything past
// that one reading is a Temporal.Duration, including what is saved: durations
// go to file in their own ISO 8601 form rather than as a count of milliseconds,
// so an exported file says what its numbers are.
//
// Nothing here may reach for Temporal while it is being loaded: shell.js
// imports the timer on every browser and only then asks whether Temporal is
// there, and would be taken down before it could say that the browser is too
// old for the game.

/**
 * A measured stretch of milliseconds as a balanced duration.
 *
 * Truncated rather than rounded: a clock shows the time that has passed, and
 * rounding up would show a hundredth that has not.
 */
export function duration(ms: number): Temporal.Duration {
  return Temporal.Duration.from({ milliseconds: Math.trunc(ms) }).round({
    largestUnit: "hour",
    smallestUnit: "millisecond",
  });
}

/**
 * When something happened, in the zone it happened in.
 *
 * Wall clock rather than the monotonic one a run is measured with: this says
 * which evening a time was set on, which is a different question from how long
 * it took and is the only one a calendar can answer. Kept only for what is
 * shown as a date; a moment nobody reads off a calendar is an Instant.
 */
export function stamp(): Temporal.ZonedDateTime {
  return Temporal.Now.zonedDateTimeISO();
}

/**
 * The moment this many days ago, in epoch milliseconds.
 *
 * Days off the calendar here rather than stretches of 24 hours: the same time
 * of day, whichever way the clocks have changed in between.
 */
export function daysAgo(days: number): number {
  return stamp().subtract({ days }).epochMilliseconds;
}

/** How many dates back from today a moment was, by the calendar here. */
export function daysSince(epochMs: number): number {
  const now = stamp();

  return Temporal.Instant.fromEpochMilliseconds(epochMs)
    .toZonedDateTimeISO(now.timeZoneId)
    .toPlainDate()
    .until(now.toPlainDate(), { largestUnit: "day" }).days;
}

/**
 * A duration read back from a file, or null if it is not one.
 *
 * Balanced the way duration() balances, because everything that shows one
 * reads its fields: PT90S is a duration like any other, and would come out as
 * 0:90.00. Rounding also refuses what is no length of time without a calendar
 * to say how long a month is, which would otherwise throw at the first thing
 * to compare it. Nothing timed here runs backwards, so neither may this.
 */
export function parseDuration(value: unknown): Temporal.Duration | null {
  if (typeof value !== "string") return null;

  try {
    const d = Temporal.Duration.from(value).round({
      largestUnit: "hour",
      smallestUnit: "millisecond",
      roundingMode: "trunc",
    });

    return d.sign < 0 ? null : d;
  } catch {
    return null;
  }
}

/**
 * A stamp read back from a file, or null if it is not one.
 *
 * The epoch is not one either: files written before a missing stamp was null
 * have it there instead.
 *
 * The offset it was written with is believed over the zone's own rules: those
 * are revised, and a browser that has them differently from the one that wrote
 * the stamp would by default refuse it. The offset is what says which moment
 * it was.
 */
export function parseStamp(value: unknown): Temporal.ZonedDateTime | null {
  if (typeof value !== "string") return null;

  try {
    const when = Temporal.ZonedDateTime.from(value, { offset: "use" });

    return when.epochMilliseconds === 0 ? null : when.withCalendar("iso8601");
  } catch {
    return null;
  }
}

/**
 * A moment read back from a file, or null if it is not one.
 *
 * Files written while these were kept with their zone read the same: the
 * offset says which moment it was, and the zone after it is passed over. The
 * epoch is nothing here too; see parseStamp().
 */
export function parseInstant(value: unknown): Temporal.Instant | null {
  if (typeof value !== "string") return null;

  try {
    const when = Temporal.Instant.from(value);

    return when.epochMilliseconds === 0 ? null : when;
  } catch {
    return null;
  }
}

export function longer(
  a: Temporal.Duration,
  b: Temporal.Duration,
): Temporal.Duration {
  return Temporal.Duration.compare(a, b) >= 0 ? a : b;
}

export function shorter(
  a: Temporal.Duration,
  b: Temporal.Duration,
): Temporal.Duration {
  return Temporal.Duration.compare(a, b) <= 0 ? a : b;
}

/** A time on the clock: m:ss.cc, and h:mm:ss.cc once there is an hour to show. */
export function formatDuration(d: Temporal.Duration): string {
  const t = d.abs();
  const cs = String(Math.trunc(t.milliseconds / 10)).padStart(2, "0");
  const ss = String(t.seconds).padStart(2, "0");

  return t.hours > 0
    ? `${t.hours}:${String(t.minutes).padStart(2, "0")}:${ss}.${cs}`
    : `${t.minutes}:${ss}.${cs}`;
}

/**
 * A difference against another run, always signed.
 *
 * Read at a glance rather than studied, so it is shown to a tenth and only as
 * precisely as it has to be: seconds while it is under a minute, minutes after.
 */
export function formatDelta(d: Temporal.Duration): string {
  const sign = d.sign < 0 ? "−" : "+";
  const t = d.abs();
  const tenth = Math.trunc(t.milliseconds / 100);
  const ss = String(t.seconds).padStart(2, "0");

  if (t.hours > 0) {
    return `${sign}${t.hours}:${String(t.minutes).padStart(2, "0")}:${ss}`;
  }

  return t.minutes > 0
    ? `${sign}${t.minutes}:${ss}.${tenth}`
    : `${sign}${t.seconds}.${tenth}`;
}

/**
 * The day a time was set on.
 *
 * Shown as the date where it was set and nothing finer - which evening a time
 * was set on is the question a stamp is kept for, and the clock time it
 * happened at says no more about the run than the duration beside it already
 * does.
 */
export function formatDay(when: Temporal.ZonedDateTime): string {
  return when.toPlainDate().toLocaleString();
}
