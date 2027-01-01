// Today's numbers as the phone last posted them (core `DeskDay`), worded as the app words them.

/** "25 min", "2 hr", "2 hr 25 min", as the app's `minutesLabel`. */
export function minutesLabel(m) {
  const h = Math.floor(m / 60), r = m % 60;
  return h === 0 ? `${r} min` : r === 0 ? `${h} hr` : `${h} hr ${r} min`;
}

/** Whether the phone posted this day today. */
export const isToday = (day, now = new Date()) => new Date(day.at * 1000).toDateString() === now.toDateString();

/** The budget ring: how full it is and what's left. */
export function budgetOf({ share, done }) {
  return { progress: share ? Math.min(1, done / share) : 0, title: share ? `${minutesLabel(Math.max(0, share - done))} left` : "Nothing required today" };
}

export const totalOf = (tracked) => tracked.reduce((sum, t) => sum + t.minutes, 0);

/** "9:05", as the app's `TimeText.clock`. */
export function clock(at) {
  const d = new Date(at * 1000);
  return `${d.getHours()}:${String(d.getMinutes()).padStart(2, "0")}`;
}
