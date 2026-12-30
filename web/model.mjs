// TaskDeck v5. Dates on disk use the whole-second ISO format read by Swift JSONDecoder.
const priorities = ['normal', 'important', 'urgent'];
const repeats = ['none', 'daily', 'weekdays', 'weekly', 'monthly'];
// The native session store uses a signed 32-bit integer for elapsed seconds.
const maxFocusSeconds = 2147483647;
const validEstimate = value => Number.isInteger(value) && value >= 1 && value <= 3600;
const dateOnly = /^\d{4}-\d{2}-\d{2}$/;
const uuidPattern = /^[a-f\d]{8}-(?:[a-f\d]{4}-){3}[a-f\d]{12}$/i;

function check(condition, message) {
  if (!condition) throw new Error(message);
}

function uuid(value) {
  check(typeof value === 'string' && uuidPattern.test(value), 'Invalid identifier.');
  return value.toLowerCase();
}

function newID() {
  if (crypto.randomUUID) return crypto.randomUUID();
  // randomUUID requires HTTPS. Also support a local development server on a LAN.
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  return Array.from(bytes, (b, i) => ([4, 6, 8, 10].includes(i) ? '-' : '') + b.toString(16).padStart(2, '0')).join('');
}

function text(value = '') {
  check(typeof value === 'string', 'Expected a text field.');
  return value.trim();
}

function title(value) {
  const result = text(value);
  check(result, 'A task or step needs a title.');
  return result;
}

function list(value) {
  check(Array.isArray(value), 'Expected a list of records.');
  return value;
}

function unique(records) {
  const ids = new Set(records.map(record => record.id));
  check(ids.size === records.length, 'Duplicate identifiers in task data.');
  return records;
}

function date(value) {
  if (value instanceof Date) {
    check(Number.isFinite(value.getTime()), 'Invalid date.');
    return value;
  }
  check(typeof value === 'string' && /^\d{4}-\d{2}-\d{2}(?:T|$)/.test(value), 'Expected an ISO date.');
  const result = new Date(dateOnly.test(value) ? value + 'T00:00:00' : value);
  const calendarDay = value.slice(0, 10);
  check(Number.isFinite(result.getTime()) && new Date(calendarDay).toISOString().startsWith(calendarDay), 'Invalid date.');
  return result;
}

function iso(value) {
  return date(value).toISOString().replace(/\.\d{3}Z$/, 'Z');
}

const optionalDate = value => value == null || value === '' ? null : iso(value);
const pad = n => String(n).padStart(2, '0');

export function dayKey(value = new Date()) {
  const d = date(value);
  return [String(d.getFullYear()).padStart(4, '0'), pad(d.getMonth() + 1), pad(d.getDate())].join('-');
}

function plusDays(value, count) {
  const d = new Date(date(value));
  d.setDate(d.getDate() + count);
  return d;
}

function quickToken(word, now) {
  if (/^@(inbox|收件箱)$/i.test(word)) return ['dueAt', null];
  const schedule = /^@(today|tomorrow|今天|明天|[1-9]\d{3}-\d{2}-\d{2})(?:\/([01]\d|2[0-3]):([0-5]\d))?$/i.exec(word);
  if (schedule) {
    const [, target, hour = '09', minute = '00'] = schedule;
    if (dateOnly.test(target) && Number(target.slice(0, 4)) < 1583) return null;
    const day = dateOnly.test(target) ? target
      : dayKey(/^(tomorrow|明天)$/i.test(target) ? plusDays(now, 1) : now);
    const local = new Date(day + 'T' + hour + ':' + minute + ':00');
    // Date normalizes impossible days and times skipped by daylight saving.
    if (!Number.isFinite(local.getTime()) || dayKey(local) !== day || local.getHours() !== Number(hour)
        || local.getMinutes() !== Number(minute) || local.getUTCFullYear() > 9999) return null;
    return ['dueAt', iso(local)];
  }
  if (/^#[\p{L}][\p{L}\p{M}\p{Nd}_-]*$/u.test(word)) return ['direction', word.slice(1)];
  if (/^![123]$/.test(word)) return ['priority', priorities[3 - Number(word[1])]];
  const duration = /^(?:(\d+)m|(\d+)h(?:(\d{1,2})m)?)$/i.exec(word);
  if (duration) {
    const [, minutes, hours, extra] = duration;
    if (hours && (Number(hours) < 1 || (extra && (Number(extra) < 1 || Number(extra) > 59)))) return null;
    const total = minutes ? Number(minutes) : Number(hours) * 60 + Number(extra || 0);
    if (validEstimate(total)) return ['estimatedMinutes', total];
  }
  return null;
}

export function parseQuickEntry(raw, now = new Date()) {
  const entry = {title: raw.trim(), estimatedMinutes: null, direction: null, priority: null,
    dueAt: null, isInbox: false, hasTokens: false};
  const words = entry.title.split(/\s+/);
  const tokens = words.map(word => quickToken(word, now));
  // Metadata alone is a literal title. Ambiguous fields always stay in the title.
  if (tokens.every(Boolean)) return entry;
  const counts = new Map();
  for (const token of tokens) {
    if (token) counts.set(token[0], (counts.get(token[0]) ?? 0) + 1);
  }
  const title = words.filter((word, index) => {
    const token = tokens[index];
    if (!token || counts.get(token[0]) !== 1) return true;
    const [key, value] = token;
    entry[key] = value;
    if (key === 'dueAt' && value === null) entry.isInbox = true;
    entry.hasTokens = true;
    return false;
  });
  if (entry.hasTokens) entry.title = title.join(' ');
  return entry;
}

function readTask(fields, now, previous) {
  const input = {...previous, ...fields};
  const dueAt = optionalDate(input.dueAt);
  const estimatedMinutes = input.estimatedMinutes ?? 25;
  const priority = input.priority ?? 'normal';
  const recurrence = dueAt ? input.recurrence ?? 'none' : 'none';
  check(validEstimate(estimatedMinutes), 'Estimate must be between 1 and 3600 minutes.');
  const originalEstimatedMinutes = validEstimate(input.originalEstimatedMinutes)
    ? input.originalEstimatedMinutes : estimatedMinutes;
  check(priorities.includes(priority) && repeats.includes(recurrence), 'Invalid priority or recurrence.');
  check(input.reminderEnabled == null || typeof input.reminderEnabled === 'boolean', 'Invalid reminder.');
  const oldSteps = new Map(previous?.subtasks.map(step => [step.id, step]));
  const subtasks = list(input.subtasks ?? []).map((item, position) => {
    const step = typeof item === 'string' ? {title: item} : item;
    const id = step.id == null || step.id === '' ? newID() : uuid(step.id);
    const merged = {...oldSteps.get(id), ...step};
    return {id, title: title(merged.title), position, createdAt: iso(merged.createdAt ?? now),
      completedAt: optionalDate(merged.completedAt)};
  });
  return {
    id: input.id == null ? newID() : uuid(input.id),
    title: title(input.title), direction: text(input.direction), notes: text(input.notes),
    estimatedMinutes, originalEstimatedMinutes, priority, dueAt, recurrence, reminderEnabled: !!(dueAt && input.reminderEnabled),
    createdAt: iso(input.createdAt ?? now), completedAt: optionalDate(input.completedAt),
    deletedAt: optionalDate(input.deletedAt), subtasks: unique(subtasks),
    generatedNextTaskID: input.generatedNextTaskID == null ? null : uuid(input.generatedNextTaskID)
  };
}

export function newDeck() {
  return {schemaVersion: 5, tasks: [], focusSessions: [], activeFocus: null, budgetMinutes: 480};
}

function readSession(input) {
  const startedAt = iso(input.startedAt);
  const endedAt = iso(input.endedAt);
  const durationSeconds = input.durationSeconds;
  check(endedAt >= startedAt && Number.isInteger(durationSeconds)
    && durationSeconds >= 0 && durationSeconds <= maxFocusSeconds, 'Invalid focus session.');
  return {id: uuid(input.id), taskID: uuid(input.taskID), taskTitle: title(input.taskTitle),
    direction: text(input.direction), startedAt, endedAt, durationSeconds, note: text(input.note ?? '') || null};
}

function focusDetails(task) {
  return {taskID: task.id, taskTitle: task.title, direction: task.direction || 'Uncategorized',
    estimatedMinutes: task.estimatedMinutes};
}

export function parseDeck(source) {
  check(typeof source === 'string' && new TextEncoder().encode(source).length <= 50 * 1024 * 1024,
    'Expected a JSON document no larger than 50 MB.');
  const input = JSON.parse(source);
  const legacy = Array.isArray(input);
  const deck = newDeck();
  if (!legacy) {
    check(input && Number.isInteger(input.schemaVersion) && input.schemaVersion >= 1 && input.schemaVersion <= 5,
      'Unsupported TaskDeck archive.');
    deck.budgetMinutes = input.budgetMinutes ?? deck.budgetMinutes;
    check(Number.isInteger(deck.budgetMinutes) && deck.budgetMinutes >= 15 && deck.budgetMinutes <= 1440,
      'Invalid daily budget.');
    deck.focusSessions = unique(list(input.focusSessions).map(readSession));
  }
  const now = new Date();
  deck.tasks = unique(list(legacy ? input : input.tasks).map(item => {
    if (item?.subtasks) list(item.subtasks).sort((a, b) => a.position - b.position);
    return readTask(item, now);
  }));
  unique(deck.tasks.flatMap(task => task.subtasks));
  if (input.activeFocus != null) {
    const active = input.activeFocus;
    const id = uuid(active.taskID);
    const task = deck.tasks.find(t => t.id === id);
    check(task && !task.deletedAt && !task.completedAt, 'The active timer needs an open task.');
    const {accumulatedSeconds} = active;
    check(Number.isFinite(accumulatedSeconds) && accumulatedSeconds >= 0 && accumulatedSeconds <= maxFocusSeconds,
      'Invalid timer duration.');
    const initiatedAt = iso(active.initiatedAt);
    const runningSince = optionalDate(active.runningSince);
    check(!runningSince || runningSince >= initiatedAt, 'The timer cannot run before it starts.');
    const details = focusDetails(task);
    // Preserve the uncategorized label in the language used by the native app.
    if (!task.direction && active.direction) details.direction = text(active.direction);
    deck.activeFocus = {...details, initiatedAt, runningSince, accumulatedSeconds};
  }
  return deck;
}

export function serializeDeck(deck) {
  // The native reader ignores the extra budget preference.
  return JSON.stringify({...deck, exportedAt: iso(new Date())}, (key, value) =>
    value && (key.endsWith('At') || key === 'runningSince') ? iso(value) : value);
}

export function tasksFor(deck, view, now = new Date()) {
  const today = dayKey(now);
  const tomorrow = dayKey(plusDays(today, 1));
  const end = dayKey(plusDays(today, 7));
  const tasks = deck.tasks.filter(task => {
    if (view === 'trash') return !!task.deletedAt;
    if (task.deletedAt) return false;
    if (view === 'completed') return !!task.completedAt;
    const due = task.dueAt && dayKey(task.dueAt);
    if (view === 'today') return due === today && (!task.completedAt || dayKey(task.completedAt) === today);
    if (task.completedAt) return false;
    switch (view) {
      case 'inbox': return !due;
      case 'overdue': return !!due && due < today;
      case 'tomorrow': return due === tomorrow;
      case 'week': return due >= today && due < end;
      case 'all': return true;
      default: return false;
    }
  });
  if (view === 'week') return tasks.sort((a, b) => a.dueAt.localeCompare(b.dueAt));
  if (view === 'trash') return tasks.sort((a, b) => b.deletedAt.localeCompare(a.deletedAt));
  if (view === 'completed') return tasks.sort((a, b) => b.completedAt.localeCompare(a.completedAt));
  return tasks.sort((a, b) => Number(!!a.completedAt) - Number(!!b.completedAt)
    || priorities.indexOf(b.priority) - priorities.indexOf(a.priority)
    || Number(!a.dueAt) - Number(!b.dueAt)
    || (a.dueAt && a.dueAt.localeCompare(b.dueAt))
    || b.createdAt.localeCompare(a.createdAt));
}

export function budget(deck, now = new Date()) {
  const tasks = tasksFor(deck, 'today', now);
  const planned = tasks.reduce((sum, task) => sum + task.estimatedMinutes, 0);
  const gap = deck.budgetMinutes - planned;
  return {planned, available: Math.max(0, gap), excess: Math.max(0, -gap),
    completed: tasks.filter(task => task.completedAt).length, total: tasks.length};
}

function lifetimeFocusByTask(sessions) {
  const seconds = new Map();
  for (const session of sessions) {
    seconds.set(session.taskID, (seconds.get(session.taskID) ?? 0) + session.durationSeconds);
  }
  return seconds;
}

export function slotSuggestions(deck, minutes, now = new Date()) {
  if (!Number.isSafeInteger(minutes) || minutes <= 0) return [];
  const today = dayKey(now);
  const seconds = lifetimeFocusByTask(deck.focusSessions);
  const matches = [];
  for (const task of deck.tasks) {
    if (task.deletedAt || task.completedAt || task.id === deck.activeFocus?.taskID) continue;
    if (task.dueAt && dayKey(task.dueAt) > today) continue;
    const remainingSeconds = task.estimatedMinutes * 60 - (seconds.get(task.id) ?? 0);
    if (remainingSeconds > 0 && remainingSeconds <= minutes * 60) matches.push({task, remainingSeconds});
  }
  // Stored due dates are UTC ISO strings. Missing dates follow scheduled work.
  const compare = (left, right) => left < right ? -1 : left > right ? 1 : 0;
  return matches.sort((a, b) => priorities.indexOf(b.task.priority) - priorities.indexOf(a.task.priority)
    || compare(a.task.dueAt ?? 'z', b.task.dueAt ?? 'z')
    || b.remainingSeconds - a.remainingSeconds || compare(a.task.id, b.task.id));
}

// Select tasks by completion period, but compare against all their recorded work.
export function estimateReview(completed, sessions) {
  const seconds = lifetimeFocusByTask(sessions);
  function compare(originalMinutes, actualSeconds) {
    const originalSeconds = originalMinutes * 60;
    const deltaSeconds = actualSeconds - originalSeconds;
    // Math.round alone would round negative ties towards zero.
    const magnitude = Math.round(Math.abs(deltaSeconds) * 100 / originalSeconds);
    const deltaPercent = deltaSeconds < 0 && magnitude ? -magnitude : magnitude;
    return {originalMinutes, actualSeconds, deltaSeconds, deltaPercent};
  }
  let tracked = 0, original = 0, actual = 0;
  const rows = completed.map(task => {
    const originalMinutes = task.originalEstimatedMinutes;
    if (!seconds.has(task.id)) return {task, originalMinutes, actualSeconds: null};
    const actualSeconds = seconds.get(task.id);
    tracked++;
    original += originalMinutes;
    actual += actualSeconds;
    return {task, ...compare(originalMinutes, actualSeconds)};
  });
  return {rows, tracked, totals: tracked ? compare(original, actual) : null};
}

export function saveTask(deck, fields, now = new Date()) {
  const id = fields.id ? uuid(fields.id) : null;
  const previous = id ? deck.tasks.find(task => task.id === id) : null;
  // Only archive reads can supply a baseline. New occurrences start with their own estimate.
  const task = readTask({...fields, id,
    originalEstimatedMinutes: previous?.originalEstimatedMinutes ?? previous?.estimatedMinutes
  }, now, previous);
  // Keep old workspaces readable, but never save a title the native client trims to empty.
  if (!previous || Object.hasOwn(fields, 'title')) {
    check(/[^\s\u0085\u200B]/u.test(task.title), 'Enter a visible task title.');
  }
  if (task.subtasks.length) {
    const ids = new Set(task.subtasks.map(step => step.id));
    check(!deck.tasks.some(other => other !== previous && other.subtasks.some(step => ids.has(step.id))),
      'A step cannot belong to multiple tasks.');
  }
  if (deck.activeFocus?.taskID === task.id && (task.completedAt || task.deletedAt)) focusStop(deck, now);
  if (previous) Object.assign(previous, task);
  else deck.tasks.push(task);
  if (deck.activeFocus?.taskID === task.id) Object.assign(deck.activeFocus, focusDetails(task));
  return previous || task;
}

// Jump to the current calendar period, then advance until a valid future occurrence.
// Use local dates so a daylight-saving transition does not shift the time of day.
function nextDue(task, now) {
  const origin = date(task.dueAt);
  if (task.recurrence === 'monthly') {
    const gap = 12 * (now.getFullYear() - origin.getFullYear()) + now.getMonth() - origin.getMonth();
    for (let i = Math.max(1, gap); ; i++) {
      const candidate = new Date(origin);
      candidate.setMonth(origin.getMonth() + i + 1, 0);
      candidate.setDate(Math.min(origin.getDate(), candidate.getDate()));
      if (candidate > now) return iso(candidate);
    }
  }
  const stride = task.recurrence === 'weekly' ? 7 : 1;
  const gap = (Date.parse(dayKey(now)) - Date.parse(dayKey(origin))) / 86400000;
  for (let i = Math.max(1, Math.floor(gap / stride)); ; i++) {
    const candidate = plusDays(origin, i * stride);
    if (candidate <= now) continue;
    if (task.recurrence === 'weekdays' && [0, 6].includes(candidate.getDay())) continue;
    return iso(candidate);
  }
}

function findTask(deck, id) {
  const task = deck.tasks.find(item => item.id === id);
  check(task, 'Task no longer exists.');
  return task;
}

export function toggleTask(deck, id, now = new Date()) {
  const task = findTask(deck, id);
  check(!task.deletedAt, 'Restore this task before editing it.');
  if (task.completedAt) {
    task.completedAt = null;
  } else {
    if (deck.activeFocus?.taskID === id) focusStop(deck, now);
    task.completedAt = iso(now);
    if (task.dueAt && !task.generatedNextTaskID && task.recurrence !== 'none') {
      const next = saveTask(deck, {...task, id: undefined, completedAt: null, createdAt: now,
        dueAt: nextDue(task, date(now)), subtasks: task.subtasks.map(step => step.title)}, now);
      task.generatedNextTaskID = next.id;
    }
  }
  return task;
}

export function trashTask(deck, id, now = new Date()) {
  const task = findTask(deck, id);
  if (deck.activeFocus?.taskID === id) focusStop(deck, now);
  task.deletedAt = iso(now);
  return task;
}

export function restoreTask(deck, id) {
  const task = findTask(deck, id);
  task.deletedAt = null;
  return task;
}

export function focusStart(deck, id, now = new Date()) {
  const task = findTask(deck, id);
  check(!task.completedAt && !task.deletedAt, 'Select an open task to start focus.');
  const stamp = iso(now);
  if (deck.activeFocus?.taskID !== id) {
    focusStop(deck, now);
    deck.activeFocus = {...focusDetails(task), initiatedAt: stamp, accumulatedSeconds: 0};
  }
  deck.activeFocus.runningSince ??= stamp;
  return deck.activeFocus;
}

function secondsSince(start, now) {
  return start ? Math.max(0, Math.floor((date(now) - date(start)) / 1000)) : 0;
}

export function elapsed(deck, now = new Date()) {
  const active = deck.activeFocus;
  return active ? Math.floor(active.accumulatedSeconds) + secondsSince(active.runningSince, now) : 0;
}

function runningSession(active, now) {
  const durationSeconds = secondsSince(active.runningSince, now);
  if (!durationSeconds) return null;
  check(durationSeconds <= maxFocusSeconds, 'The session exceeds the supported duration.');
  const {taskID, taskTitle, direction, runningSince: startedAt} = active;
  return {id: newID(), taskID, taskTitle, direction, startedAt, endedAt: iso(now), durationSeconds, note: null};
}

export function focusPause(deck, now = new Date()) {
  const active = deck.activeFocus;
  if (!active?.runningSince) return null;
  const session = runningSession(active, now);
  const total = active.accumulatedSeconds + (session?.durationSeconds ?? 0);
  check(total <= maxFocusSeconds, 'The timer exceeds the supported duration. Stop it to save the sessions.');
  active.runningSince = null;
  active.accumulatedSeconds = total;
  if (session) deck.focusSessions.push(session);
  return session;
}

export function focusStop(deck, now = new Date(), note = '') {
  const active = deck.activeFocus;
  if (!active) return null;
  const running = runningSession(active, now);
  const {taskID, taskTitle, direction, initiatedAt: startedAt} = active;
  let last = null;
  // Older native timers may include work that predates recording a session at every pause.
  let durationSeconds = Math.round(active.accumulatedSeconds);
  for (const session of deck.focusSessions) {
    if (session.taskID !== taskID || session.startedAt < startedAt) continue;
    durationSeconds -= session.durationSeconds;
    if (!last || session.endedAt > last.endedAt) last = session;
  }
  const endedAt = active.runningSince || iso(now);
  if (durationSeconds > 0 && endedAt > startedAt) {
    last = {id: newID(), taskID, taskTitle, direction, startedAt, endedAt, durationSeconds, note: null};
    deck.focusSessions.push(last);
  }
  if (running) {
    deck.focusSessions.push(running);
    last = running;
  }
  if (last && note.trim()) last.note = note.trim();
  deck.activeFocus = null;
  return last;
}

export function focusedSeconds(deck, key = dayKey(), now = new Date()) {
  const start = date(key).getTime();
  const end = plusDays(key, 1).getTime();
  let total = 0;
  for (const session of deck.focusSessions) {
    const from = Date.parse(session.startedAt);
    const to = Date.parse(session.endedAt);
    if (from === to) {
      if (from >= start && from < end) total += session.durationSeconds;
    } else if (from < end && to > start) {
      // Cumulative rounding preserves each second exactly once across midnight.
      const part = time => Math.floor(session.durationSeconds * (time - from) / (to - from));
      total += part(Math.min(end, to)) - part(Math.max(start, from));
    }
  }
  const running = deck.activeFocus?.runningSince;
  if (running) {
    const live = Math.min(end, date(now).getTime()) - Math.max(start, Date.parse(running));
    total += Math.max(0, Math.floor(live / 1000));
  }
  return total;
}
