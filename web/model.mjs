// TaskDeck v5. Dates on disk use the whole-second ISO format read by Swift JSONDecoder.
const priorities = ['normal', 'important', 'urgent'];
const repeats = ['none', 'daily', 'weekdays', 'weekly', 'monthly', 'lastWeekday'];
export function repeatMask(rule) {
  if (typeof rule !== 'string' || !/^days-[1-9]\d{0,2}$/.test(rule)) return 0;
  const mask = Number(rule.slice(5));
  return mask <= 127 ? mask : 0;
}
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

function parseQuickTokens(raw, now) {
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

// Deadlines name a calendar day. Never convert them to local-midnight instants.
function readDeadline(value) {
  if (value == null) return null;
  check(typeof value === 'string' && dateOnly.test(value) && value >= '1583-01-01'
    && Number.isFinite(Date.parse(value)) && new Date(value).toISOString().slice(0, 10) === value,
    'Choose a valid deadline between 1583 and 9999.');
  return value;
}

function readReminder(value) {
  if (value == null) return null;
  const stamp = value instanceof Date ? iso(value) : value;
  check(typeof stamp === 'string' && /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/.test(stamp)
    && stamp >= '1583-01-01T00:00:00Z' && Number.isFinite(Date.parse(stamp)) && iso(stamp) === stamp,
    'Choose a valid reminder time between 1583 and 9999 UTC.');
  return stamp;
}

function readAvailability(value) {
  try { return readReminder(value); }
  catch { throw new Error('Choose a valid earliest start between 1583 and 9999 UTC.'); }
}

export function readyForFocus(task, tasks, now = new Date()) {
  return !task.deletedAt && !task.completedAt && !isWaiting(task,now) && !projectBlocked(task,tasks);
}

export function nextProjectStep(deck, now = new Date()) {
  return tasksFor(deck,'all',now).filter(task => task.project && readyForFocus(task,deck.tasks,now))
    .sort((a,b)=>Date.parse(a.project.deadlineAt)-Date.parse(b.project.deadlineAt))[0];
}

export function isWaiting(task, now = new Date()) {
  return !task.completedAt && !task.deletedAt && !!task.availableAt && Date.parse(task.availableAt) > +now;
}

export function deadlineBeforeAvailability(task) {
  return !!task.availableAt && !!task.deadlineDay && task.deadlineDay < dayKey(task.availableAt);
}

export function effectiveReminderAt(task) {
  return task.reminderEnabled ? task.reminderAt ?? task.dueAt ?? null : null;
}

// Only reminders observed before their time can become pending. Remember pairs
// of ID and timestamp so a reload can recover them without storing any titles.
export function reminderQueue(deck, previous = [], now = new Date()) {
  const watched = new Map(Array.isArray(previous) ? previous.filter(item => Array.isArray(item) && item.length === 2) : []);
  const checkpoint = [], pending = [];
  const current = date(now).getTime();
  for (const task of deck.tasks) {
    const at = effectiveReminderAt(task);
    if (!at || task.deletedAt || task.completedAt || projectBlocked(task,deck.tasks)) continue;
    if (Date.parse(at) <= current) {
      if (watched.get(task.id) !== at) continue;
      pending.push(task);
    }
    checkpoint.push([task.id, at]);
  }
  pending.sort((a, b) => effectiveReminderAt(a).localeCompare(effectiveReminderAt(b)) || a.id.localeCompare(b.id));
  return {checkpoint, pending};
}

export function scheduleParts(task) {
  if (task.plannedBlocks?.length) return task.plannedBlocks;
  return task.dueAt ? [{startAt:task.dueAt, minutes:task.estimatedMinutes}] : [];
}

function lastPlanStart(task) {
  return task.plannedBlocks?.at(-1)?.startAt ?? task.dueAt;
}

export function visibleStart(task, day) {
  return task.plannedBlocks?.find(p => dayKey(p.startAt) >= day)?.startAt ?? lastPlanStart(task);
}

export function displayMinutes(task, day) {
  return task.plannedBlocks?.reduce((n,p) => n + (dayKey(p.startAt) === day ? p.minutes : 0), 0) || task.estimatedMinutes;
}

// Half-open intervals let a booking end exactly at midnight on the previous workday.
export function lastOccupiedDay(start, minutes) {
  return dayKey(new Date(+date(start) + minutes * 60000 - 1000));
}

export function deadlineReference(task) {
  const last = scheduleParts(task).at(-1);
  return last ? lastOccupiedDay(last.startAt, last.minutes) : null;
}

// Preserve the historical completion-week comparison for tasks without a deadline.
function reviewPlanDay(task) {
  return task.plannedBlocks?.length ? deadlineReference(task) : task.dueAt && dayKey(task.dueAt);
}

function calendarOverlap(busy, start, minutes) {
  const from = +date(start), to = from + minutes * 60000;
  return busy.some(span => Date.parse(span.startAt) < to && from < Date.parse(span.endAt));
}

function readSchedule(input, previous, dueAt, estimate) {
  // An explicit date or estimate edit replaces the split. Other edits preserve it.
  const reset = previous && (previous.dueAt !== dueAt || previous.estimatedMinutes !== estimate);
  const scheduleLocked = reset && !dueAt ? false : input.scheduleLocked ?? false;
  check(typeof scheduleLocked === 'boolean' && (!scheduleLocked || dueAt), 'Invalid task schedule.');
  let remaining = estimate, end = -Infinity;
  const plannedBlocks = list(reset ? [] : input.plannedBlocks ?? []).map((part,index) => {
    const startAt = readReminder(part?.startAt);
    const minutes = part?.minutes;
    check(startAt && (index || startAt === dueAt) && Date.parse(startAt) >= end &&
      validEstimate(minutes) && minutes <= remaining, 'Invalid task schedule.');
    remaining -= minutes;
    end = Date.parse(startAt) + minutes * 60000;
    check(end <= 253402300800000, 'Invalid task schedule.');
    return {startAt,minutes};
  });
  return {scheduleLocked,plannedBlocks};
}

function seriesTiming(task) {
  check(typeof task?.reminderEnabled === 'boolean' && (task.reminderEnabled || !task.reminderAt), 'Invalid reminder.');
  const timing = {reminderEnabled:task.reminderEnabled};
  if (task.reminderAt) timing.reminderAt = readReminder(task.reminderAt);
  if (task.availableAt) timing.availableAt = readAvailability(task.availableAt);
  if (task.deadlineDay) timing.deadlineDay = readDeadline(task.deadlineDay);
  return timing;
}

function readTask(fields, now, previous) {
  const input = {...previous, ...fields};
  const dueAt = optionalDate(input.dueAt);
  check(!dueAt || /^\d{4}-/.test(dueAt), 'Choose a plan date within the supported range.');
  const deadlineDay = readDeadline(input.deadlineDay);
  const reminderAt = readReminder(input.reminderAt);
  const availableAt = readAvailability(input.availableAt);
  const estimatedMinutes = input.estimatedMinutes ?? 25;
  const priority = input.priority ?? 'normal';
  const recurrence = dueAt ? input.recurrence ?? 'none' : 'none';
  const interval = input.recurrenceInterval ?? 1;
  const fromCompletion = input.recurrenceFromCompletion ?? false;
  const sameRule = previous && previous.recurrence === recurrence && recurrence !== 'none'
    && previous.recurrenceInterval === interval && previous.recurrenceFromCompletion === fromCompletion;
  const origin = previous && !Object.hasOwn(fields, 'recurrenceOriginAt')
    ? sameRule ? occurrenceMove(previous, dueAt, fields.onlyThis !== false).recurrenceOriginAt : null
    : readReminder(input.recurrenceOriginAt);
  check(!origin || (dueAt && recurrence !== 'none'), 'Invalid task schedule.');
  let anchorDay = input.recurrenceAnchorDay;
  if (previous && !Object.hasOwn(fields, 'recurrenceAnchorDay')) {
    anchorDay = recurrence === 'monthly' && !fromCompletion
      ? occurrenceMove(previous, dueAt, sameRule && fields.onlyThis !== false).recurrenceAnchorDay : null;
  }
  check(anchorDay == null || (Number.isInteger(anchorDay) && anchorDay >= 1 && anchorDay <= 31 &&
    recurrence === 'monthly' && !fromCompletion), 'Invalid monthly repeat day.');
  check(Number.isInteger(interval) && interval >= 1 && interval <= 99, 'Repeat every 1 to 99 units.');
  check(typeof fromCompletion === 'boolean', 'Invalid repeat basis.');
  check(validEstimate(estimatedMinutes), 'Estimate must be between 1 and 3600 minutes.');
  const originalEstimatedMinutes = validEstimate(input.originalEstimatedMinutes)
    ? input.originalEstimatedMinutes : estimatedMinutes;
  check(priorities.includes(priority) && (repeats.includes(recurrence) || repeatMask(recurrence) !== 0), 'Invalid priority or recurrence.');
  check(input.reminderEnabled == null || typeof input.reminderEnabled === 'boolean', 'Invalid reminder.');
  const oldSteps = new Map(previous?.subtasks.map(step => [step.id, step]));
  const subtasks = list(input.subtasks ?? []).map((item, position) => {
    const step = typeof item === 'string' ? {title: item} : item;
    const id = step.id == null || step.id === '' ? newID() : uuid(step.id);
    const merged = {...oldSteps.get(id), ...step};
    return {id, title: title(merged.title), position, createdAt: iso(merged.createdAt ?? now),
      completedAt: optionalDate(merged.completedAt)};
  });
  check(input.project == null || recurrence === 'none', 'Remove the task from its project before repeating it.');
  let defaults = input.seriesTiming;
  if (previous && !Object.hasOwn(fields,'seriesTiming')) {
    const temporary = sameRule && (fields.onlyThis ?? (dueAt !== previous.dueAt || !!previous.seriesTiming || !!previous.recurrenceOriginAt));
    defaults = temporary ? previous.seriesTiming || seriesTiming(previous) : null;
    if (defaults && JSON.stringify(defaults) === JSON.stringify(seriesTiming({...input,reminderAt: input.reminderEnabled ? reminderAt : null}))) defaults = null;
  }
  check(defaults == null || (recurrence !== 'none' && dueAt), 'Invalid task schedule.');
  return {
    id: input.id == null ? newID() : uuid(input.id),
    title: title(input.title), direction: text(input.direction), notes: text(input.notes),
    estimatedMinutes, originalEstimatedMinutes, priority, dueAt, deadlineDay, recurrence,
    ...(anchorDay != null ? {recurrenceAnchorDay: anchorDay} : {}),
    ...readSchedule(input, previous, dueAt, estimatedMinutes),
    recurrenceInterval: ['daily','weekly','monthly'].includes(recurrence) ? interval : 1,
    recurrenceFromCompletion: recurrence !== 'none' && fromCompletion,
    reminderEnabled: !!(input.reminderEnabled && (dueAt || reminderAt)),
    reminderAt: input.reminderEnabled ? reminderAt : null,
    createdAt: iso(input.createdAt ?? now), completedAt: optionalDate(input.completedAt),
    deletedAt: optionalDate(input.deletedAt), subtasks: unique(subtasks),
    generatedNextTaskID: input.generatedNextTaskID == null ? null : uuid(input.generatedNextTaskID),
    ...(availableAt ? {availableAt} : {}),
    ...(input.project != null ? {project:readProject(input.project)} : {}),
    ...(defaults != null ? {seriesTiming:seriesTiming(defaults)} : {}),
    ...(origin ? {recurrenceOriginAt:origin} : {})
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
    check(input && Number.isInteger(input.schemaVersion) && input.schemaVersion >= 1 && input.schemaVersion <= 10,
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
  validateProjects(deck.tasks);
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
  check(input.focusGoalSeconds == null || (deck.activeFocus && Number.isInteger(input.focusGoalSeconds)
    && input.focusGoalSeconds > 0 && input.focusGoalSeconds <= 3600 * 60), 'Invalid timer goal.');
  return deck;
}

export function keepSample(workspace, id) {
  check(workspace.deck.tasks.some(t => t.id === id), 'Task no longer exists.');
  workspace.samples = workspace.samples.filter(item => item !== id);
}

export function withoutSamples(data) {
  const copy = structuredClone(data.deck);
  const ids = new Set(data.samples);
  copy.tasks = copy.tasks.filter(t=>!ids.has(t.id));
  copy.focusSessions = copy.focusSessions.filter(s=>!ids.has(s.taskID));
  if (ids.has(copy.activeFocus?.taskID)) copy.activeFocus = null;
  return copy;
}

export function serializeDeck(deck, slotGoal, {includeCurrentBlock = false, exportedAt = new Date()} = {}) {
  const focusGoalSeconds = matchingSlotGoal(deck, slotGoal)?.seconds;
  const focusBlock = includeCurrentBlock ? transferableBlock(deck,slotGoal) : undefined;
  const schemaVersion = deck.tasks.some(t => t.project) ? 10 : deck.tasks.some(t => t.seriesTiming) ? 9 : focusBlock ? 8 : deck.tasks.some(t => t.availableAt) ? 7 :
    deck.tasks.some(t => t.recurrenceOriginAt) ? 6 : 5;
  // The native reader ignores the extra budget preference.
  return JSON.stringify({...deck, schemaVersion, focusGoalSeconds, focusBlock, exportedAt: exportedAt === null ? undefined : iso(exportedAt)}, (key, value) =>
    value && (key.endsWith('At') || key === 'runningSince') ? iso(value) : value);
}

export const priorityFilters = {all:'All priorities',normal:'Normal',important:'Important',urgent:'Urgent'};
export const dateFilters = {all:'All dates',overdue:'Past plan time',today:'Planned today',upcoming:'Upcoming',
  unscheduled:'Unscheduled',waiting:'Waiting to start',hasDeadline:'Has deadline',deadlineToday:'Deadline today',pastDeadline:'Past deadline'};

export function matchesTaskFilters(task, priority, filter, now = new Date()) {
  if (priority !== 'all' && task.priority !== priority) return false;
  switch (filter) {
    case 'all': return true;
    case 'overdue': return !task.completedAt && !!task.dueAt && date(lastPlanStart(task)) < now;
    case 'today': return scheduleParts(task).some(p => dayKey(p.startAt) === dayKey(now));
    case 'upcoming': return !task.completedAt && scheduleParts(task).some(p => dayKey(p.startAt) > dayKey(now));
    case 'unscheduled': return !task.dueAt;
    case 'waiting': return isWaiting(task, now);
    case 'hasDeadline': return !!task.deadlineDay;
    case 'deadlineToday': return task.deadlineDay === dayKey(now);
    case 'pastDeadline': return !task.completedAt && !!task.deadlineDay && task.deadlineDay < dayKey(now);
    default: return false;
  }
}

export function parseSavedViews(raw) {
  const views = JSON.parse(raw ?? '[]');
  const names = new Set();
  check(Array.isArray(views), 'Invalid saved views.');
  for (const saved of views) {
    check(saved && ['name','view','direction','query','priority','date','sort'].every(key => typeof saved[key] === 'string')
        && /[^\s\u0085\u200B]/u.test(saved.name) && Array.from(saved.name).length <= 48
        && ['today','inbox','overdue','tomorrow','week','all','completed','trash'].includes(saved.view)
        && (!Object.hasOwn(saved, 'limitToList') || typeof saved.limitToList === 'boolean')
        && ['default','due','estimate','newest'].includes(saved.sort)
        && Object.hasOwn(priorityFilters, saved.priority) && Object.hasOwn(dateFilters, saved.date),
      'Invalid saved view. Use a name of 1–48 visible characters.');
    const key = saved.name.trim().toLowerCase();
    check(!names.has(key), 'That view name is already taken.');
    names.add(key);
  }
  return views;
}

export function searchTasks(deck, {view, direction, query, limitToList}, now = new Date()) {
  const needle = query.trim().toLowerCase();
  const base = needle && !limitToList ? deck.tasks.filter(task => !task.deletedAt)
    : tasksFor(deck,view,now).filter(task => !direction || task.direction === direction);
  return !needle ? base : base.filter(task =>
    [task.title, task.notes, task.direction, ...task.subtasks.map(step => step.title)]
      .some(value => value.toLowerCase().includes(needle)));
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
    if (view === 'today') return scheduleParts(task).some(p => dayKey(p.startAt) === today) && (!task.completedAt || dayKey(task.completedAt) === today);
    if (task.completedAt) return false;
    switch (view) {
      case 'inbox': return !due;
      case 'overdue': return !!due && dayKey(lastPlanStart(task)) < today;
      case 'tomorrow': return scheduleParts(task).some(p => dayKey(p.startAt) === tomorrow);
      case 'week': return scheduleParts(task).some(p => dayKey(p.startAt) >= today && dayKey(p.startAt) < end);
      case 'all': return true;
      default: return false;
    }
  });
  if (view === 'week') return tasks.sort((a, b) => visibleStart(a,today).localeCompare(visibleStart(b,today)));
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
  const day = dayKey(now);
  const planned = tasks.flatMap(scheduleParts).reduce((sum, p) => sum + (dayKey(p.startAt) === day ? p.minutes : 0), 0);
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

// Preserve occupied intervals, including an implicit single booking. The current
// estimate uses whole minutes, so a partial minute of recorded work rounds up.
export function reviseRemaining(deck, id, minutes) {
  const task = findTask(deck, id);
  check(!task.completedAt && !task.deletedAt && deck.activeFocus?.taskID !== id,
    'Finish focus and choose an open task before updating work left.');
  const seconds = lifetimeFocusByTask(deck.focusSessions).get(id) ?? 0;
  const estimate = Math.ceil(seconds / 60) + minutes;
  check(validEstimate(minutes) && validEstimate(estimate), 'Enter positive minutes within the 3600-minute total.');
  if (estimate === task.estimatedMinutes) return task;
  const plannedBlocks = scheduleParts(task);
  check(plannedBlocks.reduce((total,part) => total + part.minutes, 0) <= estimate,
    'The new estimate must cover all existing bookings.');
  const schedule = readSchedule({...task,plannedBlocks}, null, task.dueAt, estimate);
  Object.assign(task, schedule, {estimatedMinutes:estimate});
  return task;
}

export function slotSuggestions(deck, minutes, now = new Date()) {
  if (!Number.isSafeInteger(minutes) || minutes <= 0) return [];
  const today = dayKey(now);
  const seconds = lifetimeFocusByTask(deck.focusSessions);
  const matches = [];
  for (const task of deck.tasks) {
    if (task.id === deck.activeFocus?.taskID || !readyForFocus(task,deck.tasks,now)) continue;
    if (task.dueAt && dayKey(visibleStart(task,today)) > today) continue;
    const remainingSeconds = task.estimatedMinutes * 60 - (seconds.get(task.id) ?? 0);
    if (remainingSeconds > 0 && remainingSeconds <= minutes * 60) matches.push({task, remainingSeconds});
  }
  // Stored due dates are UTC ISO strings. Missing dates follow scheduled work.
  const compare = (left, right) => left < right ? -1 : left > right ? 1 : 0;
  return matches.sort((a, b) => priorities.indexOf(b.task.priority) - priorities.indexOf(a.task.priority)
    || compare(a.task.dueAt ?? 'z', b.task.dueAt ?? 'z')
    || b.remainingSeconds - a.remainingSeconds || compare(a.task.id, b.task.id));
}

// Civil day labels and elapsed time are separate. Midnight can be missing,
// a day can be skipped entirely, and a local clock can repeat an hour.
export function plannerBounds(day) {
  if (typeof day !== 'string' || !dateOnly.test(day) || day < '1583-01-01') return null;
  const [year, month, number] = day.split('-').map(Number);
  const start = new Date(year, month - 1, number);
  if (dayKey(start) !== day) return null;
  return {start: +start, end: +new Date(year, month - 1, number + 1)};
}

export function plannerDays(value = new Date(), week = false) {
  const day = typeof value === 'string' && dateOnly.test(value) ? value : dayKey(value);
  if (!plannerBounds(day)) return [];
  if (!week) return [day];
  const anchor = new Date(day);
  const monday = +anchor - (anchor.getUTCDay() + 6) % 7 * 86400000;
  return Array.from({length: 7}, (_, index) => new Date(monday + index * 86400000).toISOString().slice(0, 10))
    .filter(plannerBounds);
}

function supportedPlacement(instant) {
  return instant.getFullYear() >= 1583 && instant.getFullYear() <= 9999
    && instant.getUTCFullYear() >= 1583 && instant.getUTCFullYear() <= 9999;
}

export function plannerSlot(day, minute) {
  if (!Number.isInteger(minute) || minute < 0 || minute >= 1440) return null;
  return plannerInstant(day, pad(Math.floor(minute / 60)) + ':' + pad(minute % 60));
}

export function plannerInstant(day, clock, original = null) {
  if (!plannerBounds(day) || !/^\d\d:\d\d(?::\d\d)?$/.test(clock)) return null;
  const wall = clock.length === 5 ? clock + ':00' : clock;
  if (original) {
    const current = date(original);
    const time = [current.getHours(), current.getMinutes(), current.getSeconds()].map(pad).join(':');
    if (dayKey(current) === day && wall === time) return iso(current);
  }
  try {
    const instant = inputInstant(day + 'T' + wall);
    return supportedPlacement(instant) ? iso(instant) : null;
  } catch { return null; }
}

export function plannerSuggestion(day, now = new Date()) {
  const current = date(now);
  const minute = current.getHours() * 60 + current.getMinutes();
  const target = dayKey(current) === day ? Math.min(1425, (Math.floor(minute / 15) + 1) * 15) : 540;
  return plannerSlot(day, target);
}

export function plannerFits(task, start) {
  const instant = inputInstant(start);
  return supportedPlacement(instant)
    && supportedPlacement(new Date(+instant + task.estimatedMinutes * 60000 - 1000));
}

const scheduled = task => task.dueAt && !task.completedAt && !task.deletedAt;

export function planBlocks(deck, day) {
  const bounds = plannerBounds(day);
  if (!bounds) return [];
  const blocks = [];
  for (const task of deck.tasks) {
    if (!scheduled(task)) continue;
    let snapshot;
    for (const part of scheduleParts(task)) {
      const start = Date.parse(part.startAt), end = start + part.minutes * 60000;
      if (start >= bounds.end || end <= bounds.start) continue;
      snapshot ??= structuredClone(task);
      blocks.push({task: snapshot, start: Math.max(bounds.start, start),
        end: Math.min(bounds.end, end), column: 0, columnCount: 1});
    }
  }
  blocks.sort((a, b) => a.start - b.start || b.end - a.end || a.task.id.localeCompare(b.task.id));
  // Walk the starts and ends once. A min-heap of released column numbers
  // keeps the first-free rule even when thousands of tasks overlap.
  const endings = blocks.slice().sort((a, b) => a.end - b.end);
  const free = [];
  let released = 0, first = 0, width = 0;
  function release(column) {
    let index = free.length;
    while (index) {
      const parent = Math.floor((index - 1) / 2);
      if (free[parent] <= column) break;
      free[index] = free[parent];
      index = parent;
    }
    free[index] = column;
  }
  function take() {
    if (!free.length) return width++;
    const column = free[0], last = free.pop();
    if (!free.length) return column;
    let index = 0;
    while (2 * index + 1 < free.length) {
      let child = 2 * index + 1;
      if (free[child + 1] < free[child]) child++;
      if (free[child] >= last) break;
      free[index] = free[child];
      index = child;
    }
    free[index] = last;
    return column;
  }
  function finishGroup(until) {
    while (first < until) blocks[first++].columnCount = width;
    free.length = 0;
    width = 0;
  }
  for (const [index, block] of blocks.entries()) {
    while (released < index && endings[released].end <= block.start) release(endings[released++].column);
    if (released === index) finishGroup(index);
    block.column = take();
  }
  finishGroup(blocks.length);
  return blocks.map(block => ({
    ...block, start: iso(new Date(block.start)), end: iso(new Date(block.end)),
    hasConflicts: block.columnCount > 1,
    // Inspect a single block on demand instead of retaining all pairwise lists.
    get conflicts() {
      return blocks.filter(other => other !== block && other.start < block.end && other.end > block.start)
        .map(other => other.task);
    }
  }));
}

// Check the whole interval, including days outside the displayed planner.
export function plannerConflicts(deck, task, start) {
  const from = +inputInstant(start);
  const targets = from === Date.parse(task.dueAt) ? scheduleParts(task)
    : [{startAt:iso(new Date(from)), minutes:task.estimatedMinutes}];
  return deck.tasks.filter(other => {
    if (!scheduled(other) || task.id === other.id) return false;
    return scheduleParts(other).some(p => targets.some(t => Date.parse(t.startAt) < Date.parse(p.startAt) + p.minutes * 60000
      && Date.parse(p.startAt) < Date.parse(t.startAt) + t.minutes * 60000));
  }).sort((a, b) => Date.parse(a.dueAt) - Date.parse(b.dueAt) || a.id.localeCompare(b.id))
    .map(other => structuredClone(other));
}

// Review a single proposed booking. The projected timer occupies only its
// remaining time. Its own task may move without colliding with itself.
export function repeatMoveReview(deck, task, start, busy = [], now = new Date(), focusUntil = runningGoalEnd({deck})) {
  const from = +date(start), to = from + task.estimatedMinutes*60000, day = dayKey(start);
  const dayEnd = plannerBounds(day).end;
  const others = deck.tasks.filter(t => t.id !== task.id && scheduled(t));
  const holds = repeatReservations(others,{start:from,end:Math.max(to,dayEnd)},now);
  const overlaps = h => h.from < to && from < h.to;
  const minutes = h => Math.ceil((Math.min(h.to,to)-Math.max(h.from,from))/60000);
  const hits = holds.filter(overlaps);
  const firm = hits.filter(h => !h.tentative);
  const obstacles = holds.filter(h=>!h.tentative);
  const details = [];
  for (const other of others) {
    const parts = scheduleParts(other).map(spanOf);
    obstacles.push(...parts);
    const total = parts.filter(overlaps).reduce((sum,part) => sum+minutes(part),0);
    if (total) details.push({source:'task',id:other.id,title:other.title,minutes:total});
  }
  const calendar = busy.map(b => ({from:Date.parse(b.startAt),to:Date.parse(b.endAt)}))
    .filter(b => b.from < b.to && b.from < Math.max(dayEnd,to) && b.to > from).sort((a,b)=>a.from-b.from);
  let occupied = 0, cursor = from;
  for (const b of calendar) {
    obstacles.push(b);
    if (b.from < to) occupied += Math.max(0,Math.min(to,b.to)-Math.max(cursor,b.from));
    cursor = Math.max(cursor,b.to);
  }
  if (occupied) details.push({source:'calendar',minutes:Math.ceil(occupied/60000)});
  const active = deck.activeFocus;
  if (active?.runningSince && active.taskID !== task.id && focusUntil > +now) {
    const timer = {from:+now,to:+focusUntil};
    obstacles.push(timer);
    if (overlaps(timer)) details.push({source:'focus',id:active.taskID,until:timer.to,minutes:minutes(timer)});
  }
  const bounds = dependencyBounds(task,deck.tasks,t=>scheduleParts(t).map(spanOf),new Set(),now);
  if (from < bounds.earliest || to > bounds.latest) details.push({source:'dependency',...bounds});
  if (task.project && to > Date.parse(task.project.deadlineAt)) details.push({source:'delivery',project:task.project.name,
    deadline:task.project.deadlineAt,minutes:Math.ceil((to-Date.parse(task.project.deadlineAt))/60000)});
  const waiting = isWaiting(task,from);
  const needsApproval = !!(firm.length || details.length || waiting);
  const approval = needsApproval ? JSON.stringify([from,to,waiting && task.availableAt,firm,details,calendar.filter(overlaps)]) : null;
  let alternative;
  if (needsApproval && to <= dayEnd) {
    for (let i=0;i<1440;i+=15) {
      const slot = plannerSlot(day,i), begin = Date.parse(slot);
      if (!slot || begin <= from || begin < +now || isWaiting(task,begin)) continue;
      const finish = begin + task.estimatedMinutes*60000;
      if (finish > dayEnd || finish > bounds.latest || (task.project && finish > Date.parse(task.project.deadlineAt))) break;
      if (begin < bounds.earliest) continue;
      if (!obstacles.some(h=>h.from < finish && begin < h.to)) {
        alternative = slot;
        break;
      }
    }
  }
  return {hits,firm,alternative,details,waiting,approval,repeatMinutes:hits.map(minutes)};
}

// Keep the original phase across repeated temporary moves, including month ends.
export function occurrenceMove(task, start, onlyThis = true) {
  const dueAt = optionalDate(start);
  const origin = task.recurrenceOriginAt || task.dueAt;
  const temporary = onlyThis && dueAt && task.recurrence !== 'none' && origin && origin !== dueAt;
  const sameDay = dueAt && origin && dayKey(origin) === dayKey(dueAt);
  return {dueAt, recurrenceOriginAt:temporary ? origin : null,
    recurrenceAnchorDay:temporary || sameDay ? task.recurrenceAnchorDay : null};
}

function applyOccurrenceMove(task, start, onlyThis = true) {
  if (!onlyThis) delete task.seriesTiming;
  const move = occurrenceMove(task,start,onlyThis);
  for (const [key,value] of Object.entries(move)) {
    if (value == null && key !== 'dueAt') delete task[key];
    else task[key] = value;
  }
}

export function movePlan(deck, original, start, approvedConflicts = [], approvedRepeats = [], now = new Date(), onlyThis = true, context = {}) {
  const task = findTask(deck, original.id);
  const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
  check(!task.deletedAt && !task.completedAt && same(task, original), 'This task changed. Reopen Planner.');
  const instant = inputInstant(start);
  check(!task.scheduleLocked && !task.plannedBlocks.length, 'Use Smart schedule to unlock or reschedule blocks.');
  check(plannerFits(task, instant), 'Keep the whole task between 1583 and 9999.');
  const dueAt = iso(instant);
  check(dueAt !== task.dueAt, 'Choose a different start time.');
  const conflicts = plannerConflicts(deck, task, dueAt);
  const approved = new Map(approvedConflicts.map(item => [item.id, item]));
  const review = repeatMoveReview(deck,task,dueAt,context.busy,now,context.focusUntil);
  if (Object.hasOwn(context,'approval') || review.waiting || review.details.some(d=>d.source !== 'task')) {
    check(context.approval === review.approval, 'Review the current conflicts before moving this task.');
  }
  check(same(review.firm,approvedRepeats) && conflicts.length === approvedConflicts.length &&
    conflicts.every(item => same(item, approved.get(item.id))),
    'Review the current conflicts before moving this task.');
  // A plan move keeps the recorded timer details, custom reminder, repeat rule and deadline.
  applyOccurrenceMove(task, dueAt, onlyThis);
  return task;
}

// Simulate the entire selection so later moves see earlier reservations.
export function previewBudgetMoves(deck, ids, target, busy = [], now = new Date(), focusUntil) {
  const copy = structuredClone(deck);
  const proposals = [];
  for (const id of ids) {
    const task = structuredClone(findTask(copy, id));
    const conflicts = structuredClone(plannerConflicts(copy, task, target));
    const repeats = repeatMoveReview(copy,task,target,busy,now,focusUntil);
    movePlan(copy, task, target, conflicts, repeats.firm, now, true, {busy,focusUntil,approval:repeats.approval});
    const late = !!task.deadlineDay && lastOccupiedDay(target, task.estimatedMinutes) > task.deadlineDay;
    proposals.push({task, conflicts, repeats, late, calendarOverlap:calendarOverlap(busy, target, task.estimatedMinutes)});
  }
  return proposals;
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

function prepareTask(deck, fields, now, previous) {
  // Only archive reads can supply a baseline. New occurrences start with their own estimate.
  const task = readTask({...fields,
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
  return task;
}

export function saveTask(deck, fields, now = new Date(), context) {
  const id = fields.id ? uuid(fields.id) : null;
  const previous = id ? deck.tasks.find(task => task.id === id) : null;
  const task = prepareTask(deck, {...fields, id}, now, previous);
  // Interactive scheduling supplies the reviewed proposal. Imports and plain
  // edits keep their own validation and must not re-prompt for an existing plan.
  if (context && scheduled(task) && (task.dueAt !== previous?.dueAt || task.estimatedMinutes !== previous?.estimatedMinutes
      || task.availableAt !== previous?.availableAt)) {
    const booking = task.plannedBlocks.length ? {...task,estimatedMinutes:task.plannedBlocks[0].minutes} : task;
    const current = repeatMoveReview(deck,booking,task.dueAt,context.busy,now,context.focusUntil);
    check(current.approval === (context.approval ?? null), 'Review the selected time before saving.');
  }
  if (deck.activeFocus?.taskID === task.id && (task.completedAt || task.deletedAt)) focusStop(deck, now);
  if (previous) {
    if (!task.recurrenceAnchorDay) delete previous.recurrenceAnchorDay;
    // Keep optional fields in the same order as a freshly loaded task.
    delete previous.availableAt;
    delete previous.recurrenceOriginAt;
    delete previous.project;
    delete previous.seriesTiming;
    Object.assign(previous, task);
  }
  else deck.tasks.push(task);
  if (deck.activeFocus?.taskID === task.id) Object.assign(deck.activeFocus, focusDetails(task));
  return previous || task;
}

// Use UTC midnight only to count calendar days, including 23- and 25-hour days.
function calendarStamp(value) {
  const stamp = Date.parse(dayKey(value));
  check(Number.isFinite(stamp), 'The repeat date is outside the supported range.');
  return stamp;
}

function nextOccurrence(task, now, skipping = false) {
  const origin = date(task.recurrenceOriginAt || task.dueAt);
  const timing = task.seriesTiming || task;
  if (task.recurrenceOriginAt && (!task.recurrenceFromCompletion || skipping) && now < date(task.dueAt)) {
    now = date(task.dueAt);
  }
  const anchor = task.recurrenceFromCompletion && !skipping ? now : origin;
  const monthly = task.recurrence === 'monthly';
  const stride = task.recurrenceInterval * (task.recurrence === 'weekly' ? 7 : 1);
  const gap = monthly
    ? 12 * (now.getFullYear() - anchor.getFullYear()) + now.getMonth() - anchor.getMonth()
    : (calendarStamp(now) - calendarStamp(anchor)) / 86400000;
  // Jump over missed cycles. A completion supplies a day, never a new clock time.
  for (let i = Math.max(1, Math.floor(gap / stride)); ; i++) {
    const candidate = new Date(origin);
    const month = anchor.getMonth() + (monthly ? i * stride : 0);
    let day = anchor.getDate();
    if (monthly) {
      const last = new Date(0);
      last.setUTCFullYear(anchor.getFullYear(), month + 1, 0);
      day = Math.min(task.recurrenceAnchorDay ?? day, last.getUTCDate());
    } else {
      day += i * stride;
    }
    candidate.setFullYear(anchor.getFullYear(), month, day);
    check(candidate.getFullYear() <= 9999 && candidate.getUTCFullYear() <= 9999,
      'The next plan is outside the supported range.');
    if (candidate <= now) continue;
    if (task.recurrence === 'weekdays' && [0, 6].includes(candidate.getDay())) continue;
    const mask = repeatMask(task.recurrence);
    if (mask && !(mask & (1 << ((candidate.getDay() + 6) % 7)))) continue;
    if (task.recurrence === 'lastWeekday') {
      const nextWork = new Date(candidate);
      nextWork.setDate(candidate.getDate() + (candidate.getDay() === 5 ? 3 : 1));
      if ([0,6].includes(candidate.getDay()) || nextWork.getMonth() === candidate.getMonth()) continue;
    }
    const shift = calendarStamp(candidate) - calendarStamp(origin);
    let deadlineDay = null;
    if (timing.deadlineDay) {
      const moved = new Date(Date.parse(timing.deadlineDay) + shift);
      check(moved.getUTCFullYear() >= 1583 && moved.getUTCFullYear() <= 9999,
        'The next deadline is outside the supported range.');
      deadlineDay = moved.toISOString().slice(0, 10);
    }
    let reminderAt = timing.reminderAt ?? null;
    if (reminderAt && shift) {
      const moved = new Date(reminderAt);
      moved.setDate(moved.getDate() + shift / 86400000);
      reminderAt = readReminder(moved);
    }
    let availableAt = timing.availableAt ?? null;
    if (availableAt && shift) {
      const moved = new Date(availableAt);
      moved.setDate(moved.getDate() + shift / 86400000);
      availableAt = readAvailability(moved);
    }
    return {dueAt: iso(candidate), deadlineDay, reminderAt, availableAt, reminderEnabled:timing.reminderEnabled, seriesTiming:null, recurrenceOriginAt:null,
      ...(monthly && !task.recurrenceFromCompletion ? {recurrenceAnchorDay: task.recurrenceAnchorDay ?? origin.getDate()} : {})};
  }
}

// Projections are ephemeral. Only the linked series tip may reserve time.
export function repeatReservations(tasks, bounds, now = new Date()) {
  const holds = [];
  for (const task of tasks) {
    if (!scheduled(task) || task.generatedNextTaskID || task.recurrence === 'none') continue;
    const duration = task.estimatedMinutes * 60000;
    const tentative = task.recurrenceFromCompletion;
    // Jump to the window, then advance the recurrence's own local clock.
    let after = Math.max(+now, Date.parse(task.dueAt), bounds.start - duration);
    if (tentative) after = Math.max(+now, Date.parse(task.dueAt));
    while (after < bounds.end) {
      let next;
      try { next = nextOccurrence(task,new Date(after)); }
      catch { break; } // Past the last representable date or reminder.
      const from = Date.parse(next.dueAt);
      if (!(from > after) || from >= bounds.end) break;
      if (from + duration > bounds.start) holds.push({id:task.id,title:task.title,from,to:from+duration,tentative});
      if (tentative) break;
      after = from;
    }
  }
  return holds;
}

export function repeatPreview(fields, includeTime = false) {
  if (!fields.dueAt || fields.recurrence === 'none') return [];
  const task = readTask({...fields,title:'Preview'}, new Date());
  const result = [];
  let cursor = task.dueAt;
  for (let i = 0; i < 3; i++) {
    cursor = nextOccurrence(task, date(cursor)).dueAt;
    result.push(includeTime ? cursor : dayKey(cursor));
  }
  return result;
}

function findTask(deck, id) {
  const task = deck.tasks.find(item => item.id === id);
  check(task, 'Task no longer exists.');
  return task;
}

export function skipOccurrence(deck, id, now = new Date()) {
  const task = findTask(deck, id);
  check(!task.deletedAt && !task.completedAt && task.dueAt && task.recurrence !== 'none'
    && !task.generatedNextTaskID, 'Only an open repeating task without a successor can be skipped.');
  check(deck.activeFocus?.taskID !== id, 'Finish focus before skipping this occurrence.');
  return saveTask(deck, {id, ...nextOccurrence(task, date(now), true), scheduleLocked:false, plannedBlocks:[]}, now);
}

export function toggleTask(deck, id, now = new Date()) {
  const task = findTask(deck, id);
  check(!task.deletedAt, 'Restore this task before editing it.');
  if (task.completedAt) {
    task.completedAt = null;
  } else {
    // Validate the successor before completing the task or stopping its timer.
    const completedAt = iso(now);
    let next = null;
    if (task.dueAt && !task.generatedNextTaskID && task.recurrence !== 'none') {
      next = prepareTask(deck, {...task, ...nextOccurrence(task, date(now)), id: undefined, scheduleLocked:false, plannedBlocks:[],
        createdAt: now, subtasks: task.subtasks.map(step => step.title)}, now);
    }
    if (deck.activeFocus?.taskID === id) focusStop(deck, now);
    task.completedAt = completedAt;
    if (next) {
      deck.tasks.push(next);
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

// Native backups can contain the localized default. Preserve it in the snapshot.
export function focusRecordDirection(record) {
  return !record.direction || record.direction === '未分类' ? 'Uncategorized' : record.direction;
}

// History shows entire records touching the selected period, unlike report totals
// which allocate each second to its local day. A week starts on Monday.
export function focusRecords(deck, period = 'all', query = '', now = new Date()) {
  check(['all', 'today', 'week', 'month'].includes(period), 'Choose a history period.');
  const day = date(now);
  const first = period === 'month' ? 1 : day.getDate() - (period === 'week' ? (day.getDay() + 6) % 7 : 0);
  const from = new Date(day.getFullYear(), day.getMonth(), first);
  const to = period === 'month' ? new Date(day.getFullYear(), day.getMonth() + 1, 1)
    : new Date(day.getFullYear(), day.getMonth(), first + (period === 'week' ? 7 : 1));
  const needle = text(query).toLowerCase();
  return deck.focusSessions.filter(record => {
    if (period !== 'all') {
      const start = Date.parse(record.startedAt);
      if (start >= to || (start < from && Date.parse(record.endedAt) <= from)) return false;
    }
    return !needle || [record.taskTitle, record.direction, focusRecordDirection(record), record.note]
      .some(s => s?.toLowerCase().includes(needle));
  }).sort((a, b) => b.startedAt.localeCompare(a.startedAt) || b.endedAt.localeCompare(a.endedAt)
    || a.id.localeCompare(b.id));
}

export function focusRecordLocked(deck, record) {
  const active = deck.activeFocus;
  return !!active && (record.startedAt >= active.initiatedAt || record.endedAt > active.initiatedAt);
}

function requireUnlocked(deck, record) {
  check(!focusRecordLocked(deck, record), 'Finish the current timer before changing records from that time.');
}

function recordIndex(deck, snapshot) {
  const index = deck.focusSessions.findIndex(s => s.id === snapshot.id);
  const current = deck.focusSessions[index];
  check(current && ['taskID', 'taskTitle', 'direction', 'startedAt', 'endedAt', 'durationSeconds', 'note']
    .every(key => current[key] === snapshot[key]), 'This record changed. Reopen focus history.');
  return index;
}

function overlaps(deck, record) {
  if (record.startedAt === record.endedAt) return [];
  return deck.focusSessions.filter(other => record.id !== other.id && other.startedAt < other.endedAt
    && record.startedAt < other.endedAt && other.startedAt < record.endedAt);
}

export function inputInstant(value) {
  if (value instanceof Date) return date(value);
  const stamp = typeof value === 'string'
    && /^(\d{4}-\d\d-\d\d)T([01]\d|2[0-3]):([0-5]\d)(?::([0-5]\d)(?:\.\d{1,3})?)?(Z|[+-]\d\d:\d\d)?$/.exec(value);
  check(stamp, 'Enter a valid date and time.');
  const result = date(value);
  // A local time inside a daylight-saving gap is normalized by JavaScript.
  if (!stamp[5]) check(dayKey(result) === stamp[1] && result.getHours() === Number(stamp[2])
    && result.getMinutes() === Number(stamp[3]) && result.getSeconds() === Number(stamp[4] || 0),
    'Choose a time that exists in your local time zone.');
  return result;
}

function recordTiming(deck, record, fields, now) {
  const start = inputInstant(fields.startedAt === undefined ? record.startedAt : fields.startedAt);
  const end = inputInstant(fields.endedAt === undefined ? record.endedAt : fields.endedAt);
  if (+start === Date.parse(record.startedAt) && +end === Date.parse(record.endedAt)) return record;
  check([start, end].every(d => d.getFullYear() >= 1583 && d.getFullYear() <= 9999
    && d.getUTCFullYear() >= 1583 && d.getUTCFullYear() <= 9999), 'Choose dates between 1583 and 9999.');
  check(end <= date(now), 'End time cannot be in the future.');
  const startedAt = iso(start), endedAt = iso(end);
  const durationSeconds = (Date.parse(endedAt) - Date.parse(startedAt)) / 1000;
  check(durationSeconds > 0 && durationSeconds <= maxFocusSeconds, 'Enter a positive duration within the supported range.');
  const next = {...record, startedAt, endedAt, durationSeconds};
  requireUnlocked(deck, next);
  check(!overlaps(deck, next).length, 'This time overlaps another focus record.');
  return next;
}

function recordNote(value) {
  const note = text(value ?? '');
  check(!note.includes('\u0000'), 'Remove the null character from the note.');
  return note || null;
}

function prepareRecord(deck, original, fields, now) {
  if (original) requireUnlocked(deck, original);
  const note = recordNote(fields.note === undefined ? original?.note : fields.note);
  const next = recordTiming(deck, original ?? {}, fields, now);
  const changed = !original || next.startedAt !== original.startedAt || next.endedAt !== original.endedAt
    || next.durationSeconds !== original.durationSeconds || note !== original.note;
  return {record: {...next, note}, changed};
}

export function previewFocusRecord(deck, original, fields, now = new Date()) {
  const {record, changed} = prepareRecord(deck, original, fields, now);
  return {durationSeconds: record.durationSeconds, changed};
}

// Keep a single in-memory change in the UI. Snapshots cannot be mutated by
// later edits, and neither they nor the undo information enter the archive.
const focusUndo = new WeakMap();
function commitRecord(deck, index, next) {
  const prior = deck.focusSessions[index] ?? null;
  const change = Object.freeze({
    before: prior && Object.freeze({...prior}),
    after: next && Object.freeze({...next})
  });
  focusUndo.set(change, {index, conflicts: prior ? overlaps(deck, prior).map(s => ({...s})) : []});
  if (next) deck.focusSessions[index] = next;
  else deck.focusSessions.splice(index, 1);
  return change;
}

export function addFocusRecord(deck, fields, now = new Date()) {
  const task = findTask(deck, fields.taskID);
  check(!task.deletedAt, 'Choose a task outside Trash.');
  const {taskID, taskTitle, direction} = focusDetails(task);
  const {record} = prepareRecord(deck, null, fields, now);
  return commitRecord(deck, deck.focusSessions.length, {...record, id: newID(), taskID, taskTitle, direction});
}

export function editFocusRecord(deck, original, fields, now = new Date()) {
  const index = recordIndex(deck, original);
  const {record, changed} = prepareRecord(deck, deck.focusSessions[index], fields, now);
  return changed ? commitRecord(deck, index, record) : null;
}

export function deleteFocusRecord(deck, original) {
  const index = recordIndex(deck, original);
  requireUnlocked(deck, deck.focusSessions[index]);
  return commitRecord(deck, index, null);
}

export function undoFocusRecord(deck, change) {
  const undo = focusUndo.get(change);
  check(undo, 'This change is no longer available.');
  const {before, after} = change;
  let index = undo.index;
  if (after) {
    index = recordIndex(deck, after);
    requireUnlocked(deck, after);
  } else {
    check(!deck.focusSessions.some(s => s.id === before.id), 'This record already exists.');
  }
  if (before) {
    requireUnlocked(deck, before);
    recordNote(before.note);
    // A legacy overlap can be restored, but never on top of a new time entry.
    const allowed = new Map(undo.conflicts.map(s => [s.id, s]));
    check(overlaps(deck, before).every(s => allowed.get(s.id)?.startedAt === s.startedAt
      && allowed.get(s.id)?.endedAt === s.endedAt), 'Undo would overlap a newer focus record.');
  }
  deck.focusSessions.splice(index, after ? 1 : 0, ...(before ? [{...before}] : []));
  return {before: after, after: before};
}

// A slot goal lives beside the local workspace, outside the portable deck.
export function matchingSlotGoal(deck, goal) {
  const active = deck.activeFocus;
  if (!active || !goal || goal.taskID !== active.taskID || goal.initiatedAt !== active.initiatedAt ||
      !Number.isInteger(goal.seconds) || goal.seconds <= 0 || goal.seconds > 3600 * 60) return undefined;
  const result = {taskID: active.taskID, initiatedAt: active.initiatedAt, seconds: goal.seconds};
  const block = goal.block;
  if (block && Number.isInteger(block.number) && Number.isInteger(block.count)
      && block.number > 0 && block.number <= block.count && block.count <= 3600
      && Number.isInteger(block.minutes) && block.minutes > 0 && block.minutes <= 3600
      && typeof block.startAt === 'string' && Number.isFinite(Date.parse(block.startAt))) {
    const {number,count,startAt,minutes} = block;
    result.block = {number,count,startAt,minutes};
  }
  return result;
}

// The goal can differ from the booking after an interruption or extension.
export function transferableBlock(deck, slotGoal) {
  const goal = matchingSlotGoal(deck,slotGoal);
  if (!goal?.block) return undefined;
  const task = deck.tasks.find(task=>task.id===goal.taskID);
  if (!task || task.deletedAt || task.completedAt) return undefined;
  const {number,count,startAt,minutes} = goal.block;
  const parts = scheduleParts(task), part = parts[number-1];
  if (count !== parts.length || part?.startAt !== startAt || part.minutes !== minutes) return undefined;
  const endAt = iso(new Date(Date.parse(startAt)+minutes*60000));
  return {taskID:goal.taskID,initiatedAt:goal.initiatedAt,goalSeconds:goal.seconds,number,count,startAt,endAt,minutes};
}

function importedBlock(deck, slotGoal, archive) {
  const block = archive.focusBlock;
  if (archive.schemaVersion < 8 || !slotGoal || !block || typeof block.taskID !== 'string') return undefined;
  const validated = transferableBlock(deck,{...slotGoal,block});
  if (!validated || validated.taskID !== block.taskID.toLowerCase() || validated.initiatedAt !== block.initiatedAt ||
      validated.goalSeconds !== block.goalSeconds || validated.endAt !== block.endAt) return undefined;
  const {number,count,startAt,minutes} = validated;
  return {number,count,startAt,minutes};
}

// Interrupted blocks always stay in the local workspace.
function interruptions(workspace) {
  return Array.isArray(workspace.interrupted) ? workspace.interrupted.slice(-24)
    .filter(row => row && Number.isInteger(row.remaining) && row.remaining > 0 && row.remaining <= 3600 * 60) : [];
}

export function interruptedSeconds(workspace, taskID, part) {
  return interruptions(workspace).findLast(row => row.taskID === taskID
    && row.startAt === part.startAt && row.minutes === part.minutes)?.remaining;
}

export function rememberBlock(workspace, now = new Date()) {
  const goal = matchingSlotGoal(workspace.deck, workspace.slotGoal);
  if (!goal?.block) return;
  const remaining = goal.seconds - elapsed(workspace.deck, now);
  if (remaining <= 0) return;
  const {startAt, minutes} = goal.block;
  workspace.interrupted = [...interruptions(workspace), {taskID:goal.taskID, startAt, minutes, remaining}].slice(-24);
}

export function startBlockFocus(workspace, expected, index, now = new Date()) {
  const {deck} = workspace;
  check(!deck.activeFocus, 'Finish the current timer before starting a block.');
  const task = findTask(deck, expected.id);
  const parts = scheduleParts(task);
  check(Number.isInteger(index) && parts[index] && JSON.stringify(expected) === JSON.stringify(task),
    'This task changed. Reopen Planner.');
  const {startAt, minutes} = parts[index];
  const seconds = interruptedSeconds(workspace, task.id, parts[index]) ?? minutes * 60;
  const {taskID, initiatedAt} = focusStart(deck, task.id, now);
  workspace.slotGoal = {taskID, initiatedAt, seconds, block:{number:index+1, count:parts.length, startAt, minutes}};
  workspace.interrupted = interruptions(workspace).filter(row => row.taskID !== taskID
    || row.startAt !== startAt || row.minutes !== minutes);
}

export function runningGoalEnd(workspace, mode = 'task', fixedMinutes = 25) {
  const {deck,slotGoal} = workspace;
  const active = deck.activeFocus;
  if (!active?.runningSince) return;
  const estimate = deck.tasks.find(t => t.id === active.taskID)?.estimatedMinutes ?? active.estimatedMinutes;
  const {limit,countdown} = focusTimerTarget(deck,slotGoal,mode,fixedMinutes,estimate);
  if (countdown) return Date.parse(active.runningSince) + (limit - active.accumulatedSeconds) * 1000;
}

export function reviewBlockExtension(workspace, intervals, now = new Date()) {
  const goal = matchingSlotGoal(workspace.deck, workspace.slotGoal);
  if (!goal?.block) return;
  const spent = elapsed(workspace.deck, now);
  const seconds = Math.max(spent, goal.seconds) + 300;
  if (seconds > 3600 * 60) return;
  const start = Math.floor(+now / 1000) * 1000;
  const end = start + (seconds-spent) * 1000;
  let conflict;
  function consider(from,to,source,id,title) {
    const overlap = Math.min(to,end) - Math.max(from,start);
    if (!(overlap > 0) || conflict && conflict.from <= from) return;
    const cap = spent + Math.floor((from-start)/1000);
    conflict = {source,id,title,from,to,minutes:Math.ceil(overlap / 60000),
      cap:cap > Math.max(goal.seconds,spent) && cap < seconds ? cap : undefined};
  }
  for (const task of workspace.deck.tasks.filter(scheduled)) {
    for (const part of scheduleParts(task)) {
      if (task.id === goal.taskID && part.startAt === goal.block.startAt && part.minutes === goal.block.minutes) continue;
      const {from,to} = spanOf(part);
      consider(from,to,'task',task.id,task.title);
    }
  }
  for (const hold of repeatReservations(workspace.deck.tasks,{start,end},now)) {
    if (!hold.tentative) consider(hold.from,hold.to,'projection',hold.id,hold.title);
  }
  for (const row of intervals) consider(Date.parse(row.startAt),Date.parse(row.endAt),'calendar');
  return {seconds,busy:!!conflict,conflict};
}

export function blockExtension(workspace, intervals, now = new Date()) {
  const review = reviewBlockExtension(workspace, intervals, now);
  return review && {seconds:review.seconds,busy:review.busy};
}

export function startSlotFocus(deck, id, minutes, now = new Date()) {
  const choice = slotSuggestions(deck, minutes, now).find(item => item.task.id === id);
  check(choice, 'This task no longer fits. Choose another suggestion.');
  const active = focusStart(deck, id, now);
  return {taskID: active.taskID, initiatedAt: active.initiatedAt, seconds: choice.remainingSeconds};
}

// Only the pin preference is durable. Session keys and visibility never enter
// the workspace, recovery point, calendar or portable task data.
export const focusDockKey = 'taskdeck.focusDock.pinned.v1';

export function createFocusDock(update, platform = globalThis) {
  let pinned = false, open = false, hover = false, keyboard = false, run = '', timeout;
  function publish() { update({active:!!run, open, pinned}); }
  function display(request) {
    platform.clearTimeout(timeout);
    open = !!run && (pinned || request);
    publish();
    if (open && !pinned && !hover && !keyboard) {
      timeout = platform.setTimeout(() => display(false), 1200);
    }
  }
  function load() {
    try { pinned = platform.localStorage.getItem(focusDockKey) === '1'; }
    catch { /* Keep a session-only pin when storage is unavailable. */ }
    display(open);
  }
  load();
  return {
    load,
    session(key) {
      if (key === run) { publish(); return; }
      run = key;
      if (!run) hover = keyboard = false;
      display(!!run);
    },
    reveal() { display(true); },
    pointer(inside) { hover = inside; display(open || inside); },
    keyboard(inside) { keyboard = inside; display(open || inside); },
    dismiss() { hover = keyboard = false; display(false); },
    togglePin() {
      pinned = !pinned;
      display(true);
      try { platform.localStorage.setItem(focusDockKey, pinned ? '1' : '0'); return true; }
      catch { return false; }
    }
  };
}

export function focusTimerTarget(deck, slotGoal, mode, fixedMinutes, estimate) {
  const remaining = matchingSlotGoal(deck, slotGoal)?.seconds;
  if (remaining) return {limit: remaining, countdown: true};
  return {limit: (mode === 'task' && estimate ? estimate : fixedMinutes) * 60, countdown: mode !== 'stopwatch'};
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

// Persist this pause before creating a file. A retry on an already paused
// workspace keeps the same session ID, even when the first download was blocked.
export function pauseForHandoff(workspace, expected, now = new Date()) {
  const {deck, samples} = workspace;
  const timer = deck.activeFocus;
  check(timer && !samples.includes(timer.taskID) && expected &&
    timer.taskID === expected.taskID && timer.initiatedAt === expected.initiatedAt &&
    timer.runningSince === expected.runningSince && timer.accumulatedSeconds === expected.accumulatedSeconds,
    'The timer changed. Reopen settings.');
  focusPause(deck, now);
}

export function focusStop(deck, now = new Date(), note = '') {
  const active = deck.activeFocus;
  if (!active) return null;
  const outcome = recordNote(note);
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
  if (last && outcome) last.note = outcome;
  deck.activeFocus = null;
  return last;
}

export function focusedSeconds(deck, key = dayKey(), now = new Date()) {
  // A skipped midnight can make a day start at 01:00. Compute the next
  // civil midnight independently to avoid counting its first hour twice.
  const {start, end} = plannerBounds(dayKey(key));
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

// The recovery point belongs to this browser, never to an exported TaskDeck archive.
// Keep exactly one level, so restoring it swaps the two workspaces without nesting.
function workspacePayload({deck, samples, slotGoal, daily, weekly, interrupted, commitments}) {
  return {deck: JSON.parse(serializeDeck(deck)), samples, slotGoal, interrupted,
    commitments: readCommitments(commitments), daily: dailyPreferences(deck, daily), weekly: weeklyPreferences(deck, weekly)};
}

export function encodeWorkspace(workspace) {
  return JSON.stringify({...workspacePayload(workspace), recovery: workspace.recovery,
    sharedOriginal: workspace.sharedOriginal, revision: newID()});
}

function readPayload(data) {
  const deck = parseDeck(JSON.stringify(data.deck));
  const samples = Array.isArray(data.samples) ? data.samples.map(uuid) : [];
  return {deck, samples, slotGoal: data.slotGoal, interrupted: interruptions(data), daily:dailyPreferences(deck,data.daily),
    commitments: readCommitments(data.commitments), weekly:weeklyPreferences(deck,data.weekly)};
}

export function decodeWorkspace(raw) {
  const data = JSON.parse(raw);
  // Defer validation of the recovery point. A bad snapshot must not lock a healthy workspace.
  // Older builds attached the original to the one-deep recovery point. Lift it
  // once without parsing or reserializing the original file contents.
  const original = data.sharedOriginal;
  const legacy = data.recovery?.originalFile;
  const sharedOriginal = typeof original?.source === 'string' ? original
    : typeof legacy === 'string' ? {source:legacy} : undefined;
  if (typeof legacy === 'string') delete data.recovery.originalFile;
  return {...readPayload(data), recovery:data.recovery, sharedOriginal};
}

export function previewWorkspaceImport(current, source) {
  const deck = parseDeck(source);
  const legacy = /^\s*\[/.test(source);
  let samples = [];
  if (legacy) {
    check(!current.deck.activeFocus, 'Stop the running or paused timer before importing a task list.');
    deck.focusSessions = current.deck.focusSessions;
    deck.budgetMinutes = current.deck.budgetMinutes;
    // Keep the old demo history excluded from personal exports and removable as sample data.
    const history = new Set(deck.focusSessions.map(record => record.taskID));
    const incoming = new Set(deck.tasks.map(task => task.id));
    samples = current.samples.filter(id => history.has(id) && !incoming.has(id));
  }
  const archive = legacy ? {} : JSON.parse(source);
  if (archive.budgetMinutes == null) deck.budgetMinutes = current.deck.budgetMinutes;
  const slotGoal = archive.focusGoalSeconds == null ? undefined : {
    taskID: deck.activeFocus.taskID, initiatedAt: deck.activeFocus.initiatedAt, seconds: archive.focusGoalSeconds
  };
  const block = importedBlock(deck,slotGoal,archive);
  if (block) slotGoal.block = block;
  const replacement = {deck, samples, slotGoal, interrupted: []};
  if (deck.activeFocus?.runningSince) replacement.snapshotAt = archive.exportedAt ?? null;
  return {legacy, replacement};
}

export function previewWorkspaceRestore(current) {
  check(current.recovery, 'No recovery point is available.');
  const copy = readPayload(current.recovery);
  if (copy.deck.activeFocus?.runningSince) copy.snapshotAt = current.recovery.deck.exportedAt ?? null;
  return copy;
}

// Downloading an older running timer must not count the time it spent in storage.
// Omit an untrusted timestamp so both clients still require an explicit decision.
export function serializeRecovery(current, now = new Date()) {
  const point = previewWorkspaceRestore(current);
  const deck = withoutSamples(point);
  const exportedAt = deck.activeFocus?.runningSince ? snapshotTiming(point, now).at : now;
  return serializeDeck(deck, point.slotGoal, {exportedAt});
}

// A live workspace never goes through this path. Only a historical copy has a gap.
export function snapshotTiming(replacement, now = new Date()) {
  const active = replacement.deck.activeFocus;
  if (!active?.runningSince) return null;
  const stamp = replacement.snapshotAt, start = Date.parse(active.runningSince);
  let end = NaN;
  try { if (typeof stamp === 'string') end = +date(stamp); } catch { /* Require an explicit choice. */ }
  const trusted = Number.isFinite(end) && end >= start && end <= +now;
  return {trusted, at:trusted ? stamp : null,
    saved:Math.floor(active.accumulatedSeconds) + (trusted ? Math.floor((end-start)/1000) : 0),
    gap:trusted ? Math.floor((now-end)/1000) : null, live:elapsed(replacement.deck,now)};
}

function resolveSnapshot(replacement, choice, now) {
  const timing = snapshotTiming(replacement,now);
  if (!timing) return replacement;
  const copy = structuredClone(replacement);
  delete copy.snapshotAt;
  if (choice === 'continue') {
    check(timing.live <= maxFocusSeconds, 'Invalid timer duration.');
  } else if (choice === 'saved') {
    copy.deck.activeFocus.runningSince = null;
  } else {
    check(timing.trusted && choice === 'pause', 'Check the timer snapshot before importing.');
    focusPause(copy.deck,new Date(timing.at));
  }
  return copy;
}

export function replaceWorkspace(current, replacement, choice = 'pause', now = new Date()) {
  check(!current.deck.activeFocus, 'Stop the running or paused timer before importing or restoring a workspace.');
  replacement = resolveSnapshot(replacement, choice, now);
  // Assign explicitly to clear local plans even when the caller updates the workspace in place.
  return {...replacement, commitments:readCommitments(replacement.commitments),
    sharedOriginal:current.sharedOriginal, recovery:workspacePayload(current)};
}

export function discardRecovery(workspace) {
  delete workspace.recovery;
}

export function workspaceUpdate(storage, key, expected, editing) {
  const latest = storage.getItem(key);
  if (latest === expected) return null;
  return {latest, deferred: editing || latest === null};
}

// The callback runs synchronously inside the lock, including the final stale check and setItem.
// On older engines, an overlapping readwrite transaction is also exclusive across same-origin tabs.
// The IndexedDB store holds no user data. If neither API is available we still check the last read.
export async function withStorageLock(key, write, limited, platform = globalThis) {
  let entered = false;
  try {
    if (platform.navigator?.locks?.request) {
      return await platform.navigator.locks.request(key, () => {
        entered = true;
        return write();
      });
    }
  } catch (error) {
    // A denied API may fall back. A failed write must never be retried outside its lock.
    if (entered || error.name !== 'SecurityError') throw error;
  }
  return new Promise((resolve, reject) => {
    function fallback() {
      try { limited(); resolve(write()); } catch (e) { reject(e); }
    }
    let open;
    try { open = platform.indexedDB.open('taskdeck.coordination.v1', 1); }
    catch { return fallback(); }
    open.onupgradeneeded = () => open.result.createObjectStore('locks');
    open.onerror = fallback;
    open.onsuccess = () => {
      const database = open.result;
      try {
        const transaction = database.transaction('locks', 'readwrite');
        transaction.onabort = () => reject(new Error('Could not coordinate this save. Try again.'));
        transaction.objectStore('locks').get(key).onsuccess = () => {
          try { resolve(write()); } catch (e) { reject(e); }
        };
      } catch (e) { reject(e); }
      finally { database.close(); }
    };
  });
}

export function saveWorkspace(storage, key, expected, workspace, replacing = false) {
  const raw = encodeWorkspace(workspace);
  if (storage.getItem(key) !== expected) return null;
  // A single atomic setItem commits the new deck and its recovery point together.
  try { storage.setItem(key, raw); }
  catch {
    throw new Error(replacing
      ? 'Could not save the workspace and its recovery point. Check available storage. Nothing was replaced.'
      : 'Could not save. Check browser storage and export a backup.');
  }
  return raw;
}

export const scheduleDefaults = {
  days:1, reserveRepeats:true, protectDeadlines:false, weekdaysOnly:false, lunch:false, lunchStart:720, lunchEnd:780,
  remaining:false, split:false, minimum:15, maximum:120
};

// Local work preferences never enter the task archive. Weekdays start on
// Monday. Null windows inherit the shared day and [] means explicitly closed.
export function defaultWorkHours() {
  return {days:Array(7).fill(''),preferred:{},buffer:0};
}

export function workWindows(raw, allowClosed = true) {
  const invalid = 'Use ordered, non-overlapping work hours in 15-minute steps.';
  check(typeof raw === 'string',invalid);
  const value = raw.trim().replaceAll('，',',').replaceAll('：',':').replaceAll('–','-');
  if (!value) return null;
  if (allowClosed && value === '-') return [];
  check(new TextEncoder().encode(raw.trim()).length <= 256,invalid);
  function clock(input) {
    const match = /^(\d{1,2}):(\d{2})$/.exec(input.trim());
    check(match && +match[2] < 60 && +match[2] % 15 === 0,invalid);
    return +match[1]*60 + +match[2];
  }
  const result = [];
  for (const pair of value.split(',')) {
    const split = pair.split('-');
    check(split.length === 2,invalid);
    const from = clock(split[0]), to = clock(split[1]), previous = result.at(-1);
    check(from < to && to <= 1440 && (!previous || from >= previous.to),invalid);
    if (previous?.to === from) previous.to = to;
    else result.push({from,to});
  }
  return result;
}

export function parseWorkHours(hours = defaultWorkHours()) {
  const invalid = 'Check the workday preferences and calendar buffer.';
  check(Array.isArray(hours?.days) && hours.days.length === 7 && Number.isInteger(hours.buffer) &&
    hours.buffer >= 0 && hours.buffer <= 60 && hours.preferred && typeof hours.preferred === 'object' &&
    !Array.isArray(hours.preferred),invalid);
  const preferred = new Map();
  for (const [name,value] of Object.entries(hours.preferred)) {
    check(name,invalid);
    const ranges = workWindows(value,false);
    if (ranges) preferred.set(name,ranges);
  }
  return {days:hours.days.map(value=>workWindows(value)),preferred,buffer:hours.buffer};
}

function customDay(hours, stamp) {
  return hours.days[(new Date(stamp).getDay()+6)%7];
}

function outsideHours(hours, part) {
  const windows = customDay(hours,part.from);
  if (!windows) return false;
  const day = dayKey(new Date(part.from));
  return !windows.some(range => {
    const from = Date.parse(plannerSlot(day,range.from));
    const to = range.to === 1440 ? plannerBounds(day).end : Date.parse(plannerSlot(day,range.to));
    return part.from >= from && part.to <= to;
  });
}

function paddedBusy(options, hours) {
  return (options.busy ?? []).map(b => ({from:Date.parse(b.startAt),to:Date.parse(b.endAt)}))
    .filter(b => b.from < b.to).map(b=>({...b,to:b.to+hours.buffer*60000}));
}

function preferredSlots(ranges, slots, through) {
  const last = plannerBounds(dayKey(new Date(through))).end;
  const result = [];
  for (const slot of slots) {
    if (slot.from >= last) break;
    const start = new Date(slot.from), clock = start.getHours()*60+start.getMinutes();
    const range = ranges.find(r=>clock >= r.from && clock < r.to);
    if (!range) continue;
    const to = range.to === 1440 ? slot.to : Math.min(slot.to,Date.parse(plannerSlot(dayKey(start),range.to)));
    if (to > slot.from) result.push({...slot,to});
  }
  return result;
}

const minuteMS = 60000;
const spanOf = p => ({from:Date.parse(p.startAt), to:Date.parse(p.startAt) + p.minutes * minuteMS});

function fitParts(minutes, slots, busy, options) {
  const minimum = options.split ? Math.min(minutes, options.minimum) : minutes;
  const maximum = options.split ? options.maximum : minutes;
  const free = [];
  busy.sort((a,b) => a.from - b.from);
  let cursor = 0;
  for (const slot of slots) {
    while (cursor < busy.length && busy[cursor].to <= slot.from) cursor++;
    const to = Math.min(busy[cursor]?.from ?? Infinity, slot.to);
    const capacity = Math.min(maximum, Math.floor((to - slot.from) / minuteMS));
    if (capacity < minimum) continue;
    if (!options.split) return [{startAt:slot.startAt, minutes}];
    free.push({...slot, capacity});
  }
  // The union of available minutes bounds each suffix. Redistribute a short
  // tail rather than reserving a fraction of an otherwise unplaceable task.
  const capacity = new Array(free.length + 1).fill(0);
  for (let i = free.length - 1; i >= 0; i--) {
    const gap = i + 1 === free.length ? maximum : (free[i+1].from - free[i].from) / minuteMS;
    capacity[i] = capacity[i+1] + Math.min(free[i].capacity, gap);
  }
  const failed = new Set(), result = [];
  function fill(index, left) {
    if (!left) return true;
    if (capacity[index] < left || Math.ceil(left / maximum) * minimum > left) return false;
    const key = index * (minutes + 1) + left;
    if (failed.has(key)) return false;
    failed.add(key);
    for (let i = index; i < free.length && capacity[i] >= left; i++) {
      const slot = free[i];
      let size = slot.capacity >= left ? left : Math.min(slot.capacity, left - minimum);
      while (size >= minimum) {
        let next = i + 1;
        while (next < free.length && free[next].from < slot.from + size * minuteMS) next++;
        result.push({startAt:slot.startAt, minutes:size});
        if (fill(next, left - size)) return true;
        result.pop();
        size = Math.floor((size - 1) / 15) * 15;
      }
    }
    return false;
  }
  return fill(0, minutes) ? result : [];
}

function heldBooking(task, now, protectDeadlines) {
  if (!task.dueAt) return false;
  if (task.plannedBlocks.length > 1 && Date.parse(task.dueAt) <= +now) return true;
  if (protectDeadlines && task.recurrence !== 'none' && !task.recurrenceFromCompletion && !task.generatedNextTaskID) return true;
  return scheduleParts(task).some(p => Date.parse(p.startAt) <= +now && (protectDeadlines || spanOf(p).to > +now));
}

function bookingLimit(task) {
  return Math.min(task.project ? Date.parse(task.project.deadlineAt) : Infinity,
    task.deadlineDay ? (plannerBounds(task.deadlineDay)?.end ?? Infinity) : Infinity);
}

function lateBooking(task) {
  if (!task.deadlineDay && !task.project) return false;
  const last = scheduleParts(task).at(-1);
  return !last || spanOf(last).to > bookingLimit(task);
}

// Only select scheduled, movable future tasks. Locks and the running or paused
// task still occupy their full time when finding conflicts for other tasks.
export function affectedBookings(deck, day, now = new Date(), options = {}) {
  const bounds = plannerBounds(day);
  const days = options.days ?? 1;
  if (!bounds || !Number.isInteger(days) || days < 1 || days > 14) return [];
  const {start} = bounds;
  const end = +plusDays(day,days);
  const open = deck.tasks.filter(scheduled);
  const hours = parseWorkHours(options.workHours);
  const busy = paddedBusy(options,hours);
  if (options.focusUntil > +now) busy.push({from:+now,to:options.focusUntil});
  busy.push(...repeatReservations(open,{start,end},now).filter(h => !h.tentative));
  const spans = [], eligible = new Set(), affected = new Set();
  for (const task of open) {
    const parts = scheduleParts(task).map(spanOf).filter(p => p.from < end && p.to > start);
    if (!parts.length) continue;
    for (const part of parts) spans.push({...part,id:task.id});
    const future = parts.filter(p => p.from > +now);
    const repairable = task.plannedBlocks.length > 1 && task.recurrence === 'none';
    if (!future.length || task.id === deck.activeFocus?.taskID || task.scheduleLocked ||
        (!repairable && heldBooking(task, now, true))) continue;
    eligible.add(task.id);
    if ((future.at(-1).from === Date.parse(lastPlanStart(task)) && lateBooking(task))
        || future.some(p => isWaiting(task,p.from) || outsideHours(hours,p) || busy.some(b => b.from < Math.min(end,p.to) && b.to > Math.max(start,p.from)))) {
      affected.add(task.id);
    }
  }
  let longest;
  for (const span of spans.sort((a,b) => a.from-b.from)) {
    if (longest && span.id !== longest.id && span.from < longest.to) {
      if (longest.from > +now) affected.add(longest.id);
      if (span.from > +now) affected.add(span.id);
    }
    if (!longest || longest.to < span.to) longest = span;
  }
  return [...eligible].filter(id => affected.has(id));
}

// A saved future booking can stand in for a prerequisite that was not selected.
// A missing, deleted or unfinished past step must be reviewed first.
function dependencyBounds(task, tasks, parts, moving, now) {
  let earliest = -Infinity, latest = Infinity;
  if (task.project) {
    for (const id of task.project.requires) {
      const prior = tasks.find(t => t.id === id && t.project?.id === task.project.id && !t.deletedAt);
      if (prior?.completedAt) continue;
      const end = prior && parts(prior)?.at(-1)?.to;
      earliest = Math.max(earliest, end > +now ? end : Infinity);
    }
    for (const t of tasks) {
      if (t.deletedAt || t.completedAt || t.project?.id !== task.project.id ||
          !t.project.requires.includes(task.id) || moving.has(t.id)) continue;
      latest = Math.min(latest,parts(t)?.[0]?.from ?? Infinity);
    }
  }
  return {earliest,latest};
}

function prerequisiteOrder(rows) {
  const byID = new Map(rows.map(r => [r.task.id,r]));
  const ordered = [], seen = new Set();
  function add(row) {
    if (!row || seen.has(row.task.id)) return;
    seen.add(row.task.id);
    for (const id of row.task.project?.requires ?? []) add(byID.get(id));
    ordered.push(row);
  }
  rows.forEach(add);
  return ordered;
}

export function smartPreview(deck, ids, day, startMinute, endMinute, now = new Date(), preferences = {}) {
  const options = {...scheduleDefaults, ...preferences};
  if (options.protectDeadlines) options.reserveRepeats = options.remaining = true;
  const valid = n => Number.isInteger(n) && n >= 0 && n <= 1440 && n % 15 === 0;
  check(plannerBounds(day) && valid(startMinute) && valid(endMinute) && startMinute < endMinute,
    'Choose valid work hours in 15-minute steps.');
  const {days,minimum,maximum,lunchStart,lunchEnd} = options;
  check(Number.isInteger(days) && days >= 1 && days <= 14 &&
    (!options.lunch || (valid(lunchStart) && valid(lunchEnd) && lunchStart < lunchEnd)) &&
    (!options.split || (valid(minimum) && valid(maximum) && minimum > 0 && minimum <= maximum)),
    'Check the schedule range, lunch and block limits.');
  const slots = [];
  const hours = parseWorkHours(options.workHours);
  const blocked = paddedBusy(options,hours);
  if (options.focusUntil > +now) blocked.push({from:+now,to:options.focusUntil});
  let target = day;
  for (let offset = 0; offset < days; offset++, target = dayKey(plusDays(target,1))) {
    const bounds = plannerBounds(target);
    if (!bounds) break;
    const custom = customDay(hours,bounds.start);
    if (!custom && options.weekdaysOnly && [0,6].includes(new Date(bounds.start).getDay())) continue;
    const instant = minute => minute === 1440 ? bounds.end : Date.parse(plannerSlot(target,minute));
    if (options.lunch) {
      const lunch = {from:instant(lunchStart),to:instant(lunchEnd)};
      if (!(lunch.from < lunch.to)) continue;
      blocked.push(lunch);
    }
    for (const range of custom ?? [{from:startMinute,to:endMinute}]) {
      const to = instant(range.to);
      for (let i = range.from; i < range.to; i += 15) {
        const startAt = plannerSlot(target, i), from = Date.parse(startAt);
        if (from >= +now && (!options.protectDeadlines || from > +now) && from < to) slots.push({startAt,from,to});
      }
    }
  }
  const available = deck.tasks.filter(t => !t.completedAt && !t.deletedAt);
  const reservations = task => options.reserveRepeats && slots.length && !task.recurrenceFromCompletion
    ? repeatReservations([task], {start:slots[0].from,end:slots.at(-1).to},now) : [];
  const chosen = new Set(ids);
  const tasks = available.filter(t => chosen.has(t.id) && !t.scheduleLocked);
  check(tasks.length === chosen.size && !chosen.has(deck.activeFocus?.taskID),
    'The selection has changed. Review the tasks again.');
  const compare = (a,b) => a === b ? 0 : a < b ? -1 : 1;
  tasks.sort((a,b) => priorities.indexOf(b.priority) - priorities.indexOf(a.priority)
    || compare(a.deadlineDay || 'z', b.deadlineDay || 'z')
    || compare(a.dueAt || 'z', b.dueAt || 'z') || compare(a.id,b.id));
  const seconds = options.remaining ? lifetimeFocusByTask(deck.focusSessions) : new Map();
  const bookings = new Map(available.filter(t => t.dueAt).map(t => [t.id,scheduleParts(t).map(spanOf).concat(reservations(t))]));
  const rows = tasks.map(task => ({task:structuredClone(task),start:null,plannedBlocks:[],fullyTracked:false,
    held:heldBooking(task,now,options.protectDeadlines)}));
  // Classify affected blocks against the original plan before trying any swaps.
  const rangeStart = plannerBounds(day).start, rangeEnd = +plusDays(day,days);
  for (const row of rows) {
    const task = row.task;
    if (task.plannedBlocks.length < 2 || task.recurrence !== 'none') continue;
    const affected = task.plannedBlocks.filter(part => {
      const span = spanOf(part);
      if (span.from <= +now || span.from >= rangeEnd || span.to <= rangeStart) return false;
      if (isWaiting(task,span.from) || outsideHours(hours,span)) return true;
      if (options.protectDeadlines && span.to > bookingLimit(task)) return true;
      const from = Math.max(rangeStart,span.from), to = Math.min(rangeEnd,span.to);
      const hits = b => b.from < to && b.to > from;
      if (blocked.some(hits)) return true;
      for (const [id,parts] of bookings) if (id !== task.id && parts.some(hits)) return true;
      return false;
    });
    if (affected.length) {
      row.held = false;
      row.affectedParts = affected;
    }
  }
  const slotEnds = new Map(slots.map(slot => [slot.from,slot.to]));
  const remaining = task => task.estimatedMinutes - Math.floor((seconds.get(task.id) ?? 0) / 60);
  function fitsOriginal(parts, minutes, busy) {
    return (options.split || parts.length === 1) && parts.reduce((sum,p) => sum+p.minutes,0) === minutes
      && parts.every(p => {
        const {from,to} = spanOf(p);
        return to <= slotEnds.get(from)
          && (!options.split || (p.minutes >= Math.min(options.minimum,minutes) && p.minutes <= options.maximum))
          && !busy.some(b => b.from < to && b.to > from);
      });
  }

  // Never rewrite history or spend unaffected blocks. All replacements must
  // keep their original duration and fit between their unchanged neighbours.
  function repair(row, candidates, busy) {
    const affected = new Set(row.affectedParts.map(part => part.startAt));
    const parts = [...row.task.plannedBlocks];
    for (let i = 0; i < parts.length; i++) {
      const old = parts[i];
      if (!affected.has(old.startAt)) continue;
      const earliest = i ? spanOf(parts[i-1]).to : +now;
      const next = parts.slice(i+1).find(part => !affected.has(part.startAt));
      const latest = next ? Date.parse(next.startAt) : Infinity;
      const choices = candidates.filter(slot => slot.from > +now && slot.from >= earliest
        && slot.from + old.minutes * minuteMS <= latest);
      const [replacement] = fitParts(old.minutes,choices,busy,{split:false});
      if (!replacement || spanOf(replacement).to > 253402300800000) return;
      parts[i] = replacement;
    }
    return parts;
  }

  // A swap may temporarily free selected bookings. Reject the whole candidate
  // if any of those bookings cannot be placed in full.
  function solve(ordered, keep, swap = false, prefer = true) {
    const result = prerequisiteOrder(ordered).map(row => ({...row}));
    const moving = new Set(result.filter(r=>!r.held && remaining(r.task)>0).map(r=>r.task.id));
    const placed = new Set();
    const occupied = new Map(bookings);
    if (swap) for (const row of result) {
      if (!row.held && !row.affectedParts && remaining(row.task) > 0) occupied.delete(row.task.id);
    }
    for (let pass = 0; pass < result.length; pass++) {
      let released = false;
      for (const row of result) {
        if (row.start || row.held) continue;
        const task = row.task;
        const minutes = remaining(task);
        if (minutes <= 0) { row.fullyTracked = true; continue; }
        const busy = blocked.slice();
        for (const [id,parts] of occupied) if (id !== task.id) busy.push(...parts);
        const bounds = dependencyBounds(task,deck.tasks,
          t=>moving.has(t.id) && !placed.has(t.id) ? null : occupied.get(t.id),moving,now);
        const earliest = Math.max(task.availableAt ? Date.parse(task.availableAt) : -Infinity,bounds.earliest);
        let candidates = slots.filter(slot => slot.from >= earliest && slot.from < bounds.latest);
        if (Number.isFinite(bounds.latest)) candidates = candidates.map(s=>({...s,to:Math.min(s.to,bounds.latest)}));
        if (bounds.earliest === Infinity || bounds.latest <= earliest) continue;

        if (row.affectedParts) {
          const repaired = repair(row,candidates,busy);
          if (repaired && Date.parse(repaired[0].startAt) >= bounds.earliest &&
              spanOf(repaired.at(-1)).to <= bounds.latest) {
            if (JSON.stringify(repaired) !== JSON.stringify(task.plannedBlocks)) released = true;
            placed.add(task.id);
            occupied.set(task.id,repaired.map(spanOf));
            row.start = repaired[0].startAt;
            row.plannedBlocks = repaired;
          }
          continue;
        }
        if (keep && task.dueAt && Date.parse(task.dueAt) >= earliest &&
            spanOf(scheduleParts(task).at(-1)).to <= bounds.latest && fitsOriginal(scheduleParts(task),minutes,busy)) {
          placed.add(task.id);
          row.start = task.dueAt;
          row.plannedBlocks = task.plannedBlocks;
          continue;
        }
        // Recompute predictions from each candidate. A future collision can
        // rule out one start time without ruling out the entire day.
        while (candidates.length) {
          const earliest = fitParts(minutes,candidates,busy,options);
          if (!earliest.length || spanOf(earliest.at(-1)).to > 253402300800000) break;
          let parts = earliest;
          const ranges = hours.preferred.get(task.direction);
          if (prefer && ranges) {
            const choices = preferredSlots(ranges,candidates,spanOf(earliest.at(-1)).to-1000);
            const matching = fitParts(minutes,choices,busy,options);
            if (matching.length) parts = matching;
          }
          function projection(parts) {
            const candidate = {...task,...occurrenceMove(task,parts[0].startAt)};
            const projected = reservations(candidate);
            const spans = parts.map(spanOf);
            if (projected.some(p => spans.some(b => b.from < p.to && p.from < b.to)
                || (task.dueAt !== candidate.dueAt && busy.some(b => b.from < p.to && p.from < b.to)))) return;
            return spans.concat(projected);
          }
          let holds = projection(parts);
          if (!holds && parts !== earliest) { parts = earliest; holds = projection(parts); }
          if (!holds) {
            candidates = candidates.filter(slot => slot.from > Date.parse(earliest[0].startAt));
            continue;
          }
          if (task.dueAt && JSON.stringify(parts) !== JSON.stringify(scheduleParts(task))) released = true;
          placed.add(task.id);
          occupied.set(task.id,holds);
          row.start = parts[0].startAt;
          if (parts.length !== 1 || minutes !== task.estimatedMinutes) row.plannedBlocks = parts;
          break;
        }
      }
      if (!released || swap) break;
    }
    if (swap && result.some(r => r.task.dueAt && !r.held && !r.fullyTracked && !r.start)) return null;
    // A selected successor may have failed to move. Recheck the actual result.
    for (const row of result) {
      if (!row.task.project || !scheduleMoves(row)) continue;
      const b = dependencyBounds(row.task,deck.tasks,t=>occupied.get(t.id),new Set(),now);
      const spans = occupied.get(row.task.id);
      if (spans[0].from < b.earliest || spans.at(-1).to > b.latest) return null;
    }
    return result;
  }
  const hasDelivery = rows.some(r=>r.task.project);
  if (!options.protectDeadlines && !hasDelivery) {
    const normal = solve(rows,false) ?? rows;
    if (hours.preferred.size) {
      const fallback = solve(rows,false,false,false) ?? rows;
      if (fallback.filter(r=>r.start).length > normal.filter(r=>r.start).length) return fallback;
    }
    return normal;
  }
  const byDeadline = rows.slice().sort((a,b) => bookingLimit(a.task) - bookingLimit(b.task));
  function score(plan) {
    let late = 0, unplaced = 0, moved = 0, delay = 0;
    for (const row of plan) {
      if (row.held || row.fullyTracked) continue;
      const task = row.start ? {...row.task,dueAt:row.start,plannedBlocks:row.plannedBlocks} : row.task;
      if (lateBooking(task)) late++;
      const last = task.project && scheduleParts(task).at(-1);
      if (last) delay += Math.max(0,spanOf(last).to-Date.parse(task.project.deadlineAt));
      if (!row.start) unplaced++;
      if (options.protectDeadlines && row.task.dueAt && scheduleMoves(row)) moved++;
    }
    return [late,unplaced,delay,moved];
  }
  let best = solve(rows,options.protectDeadlines) ?? rows, bestScore = score(best);
  function consider(candidate) {
    if (!candidate) return;
    const value = score(candidate);
    const first = value.findIndex((v,i) => v !== bestScore[i]);
    if (first >= 0 && value[first] < bestScore[first]) { best = candidate; bestScore = value; }
  }
  if (bestScore.some(Boolean)) {
    if (hours.preferred.size) {
      consider(solve(rows,true,false,false));
      consider(solve(byDeadline,false,false,false));
    }
    consider(solve(rows,false));
    if (options.protectDeadlines) consider(solve(byDeadline,true));
    consider(solve(byDeadline,false));
    if (rows.some(r => !r.held && r.task.dueAt)) consider(solve(byDeadline,false,true));
  }
  // Keep unrelated bookings when a swap could otherwise pull them forward.
  if (bestScore[3]) {
    const occupied = new Map(bookings);
    const project = row => ({...row.task,dueAt:row.start,plannedBlocks:row.plannedBlocks});
    for (const row of best) if (scheduleMoves(row)) occupied.set(row.task.id,scheduleParts(project(row)).map(spanOf));
    for (const row of best) {
      const task = row.task;
      if (task.project || row.affectedParts || !scheduleMoves(row) || !task.dueAt || (lateBooking(task) && !lateBooking(project(row)))) continue;
      const busy = blocked.slice();
      for (const [id,parts] of occupied) if (id !== task.id) busy.push(...parts);
      if (!isWaiting(task,date(task.dueAt)) && fitsOriginal(scheduleParts(task),remaining(task),busy)) {
        occupied.set(task.id,bookings.get(task.id));
        row.start = task.dueAt;
        row.plannedBlocks = task.plannedBlocks;
      }
    }
  }
  return best;
}

export function scheduleMoves(row) {
  return !!row.start && (row.start !== row.task.dueAt ||
    JSON.stringify(row.plannedBlocks) !== JSON.stringify(row.task.plannedBlocks));
}

// Session-only snapshots. No calendar data is stored with the workspace.
export function scheduleContext(deck) {
  return JSON.stringify([deck.tasks,deck.focusSessions,deck.activeFocus,new Intl.DateTimeFormat().resolvedOptions().timeZone]);
}

export function applySmartPlan(deck, proposal, now = new Date(), currentBusy = proposal.options?.busy ?? [], focusUntil) {
  const {day, startMinute, endMinute, rows, options} = proposal;
  check(options?.focusUntil === focusUntil && (proposal.context == null || proposal.context === scheduleContext(deck)) &&
    JSON.stringify(options?.busy ?? []) === JSON.stringify(currentBusy), 'Availability changed. Preview the plan again.');
  const current = smartPreview(deck, rows.map(r => r.task.id), day, startMinute, endMinute, now, options);
  check(JSON.stringify(rows) === JSON.stringify(current), 'Availability changed. Preview the plan again.');
  const moves = rows.filter(scheduleMoves);
  check(moves.length, 'No tasks can be moved.');
  const items = moves.map(r => ({task:findTask(deck, r.task.id), start:r.start, blocks:r.plannedBlocks,
    origin:r.task.recurrenceOriginAt, anchor:r.task.recurrenceAnchorDay, before:r.task.dueAt, beforeBlocks:r.task.plannedBlocks}));
  const previous = items.map(({task,before}) => before ? plannerConflicts(deck,task,before) : []);
  for (const item of items) {
    applyOccurrenceMove(item.task, item.start);
    item.task.plannedBlocks = structuredClone(item.blocks);
  }
  const undo = items.map((item,i) => ({task:structuredClone(item.task), before:item.before,
    origin:item.origin, anchor:item.anchor, beforeBlocks:structuredClone(item.beforeBlocks), conflicts:previous[i]}));
  if (options?.protectDeadlines || moves.some(row => row.affectedParts || row.task.project)) {
    undo[0].guard = {context:scheduleContext(deck),busy:structuredClone(currentBusy),focusUntil};
  }
  return undo;
}

export function undoSmartPlan(deck, undo, now = new Date(), currentBusy = [], focusUntil) {
  check(undo?.length, 'No plan to undo.');
  const guard = undo[0].guard;
  if (guard) check(guard.focusUntil === focusUntil && guard.context === scheduleContext(deck) && JSON.stringify(guard.busy) === JSON.stringify(currentBusy)
    && undo.every(item => {
      const original = {...item.task,dueAt:item.before,plannedBlocks:item.beforeBlocks};
      const started = task => scheduleParts(task).filter(p => Date.parse(p.startAt) <= +now);
      return JSON.stringify(started(item.task)) === JSON.stringify(started(original));
    }),
    'The schedule, timer or calendar changed, or a booking started.');
  const ids = new Set(undo.map(item => item.task.id));
  const edits = undo.map(item => {
    const task = findTask(deck, item.task.id);
    check(JSON.stringify(task) === JSON.stringify(item.task) && task.id !== deck.activeFocus?.taskID,
      'A moved task changed. Review the plan instead.');
    const original = {dueAt:item.before,plannedBlocks:item.beforeBlocks};
    if (item.anchor != null) original.recurrenceAnchorDay = item.anchor;
    if (item.origin != null) original.recurrenceOriginAt = item.origin;
    if (item.before) {
      check(!plannerConflicts(deck, {...task,...original}, item.before).some(t => !ids.has(t.id) &&
        !item.conflicts.some(old => old.id === t.id && old.estimatedMinutes === t.estimatedMinutes &&
          JSON.stringify(scheduleParts(old)) === JSON.stringify(scheduleParts(t)))),
        'A previous time is occupied. Review the plan instead.');
    }
    return {task, original};
  });
  for (const {task, original} of edits) {
    if (!original.recurrenceOriginAt) delete task.recurrenceOriginAt;
    Object.assign(task, original);
  }
}

// Priorities are a local workspace preference, kept out of portable task archives.
export function dailyPreferences(deck, daily, now = new Date()) {
  const day = dayKey(now);
  const selection = daily?.day === day ? daily : daily?.tomorrow;
  if (selection?.day !== day || !Array.isArray(selection.ids) || selection.ids.length > 3) return undefined;
  const tasks = new Map(deck.tasks.map(task => [task.id, task]));
  const ids = [...new Set(selection.ids)].filter(id => {
    const task = tasks.get(id);
    return task && !task.deletedAt && (!task.completedAt || dayKey(task.completedAt) === day);
  });
  if (!ids.length) return undefined;
  const next = selection.tomorrow;
  if (next?.day === dayKey(plusDays(day, 1)) && Array.isArray(next.ids) && next.ids.length <= 3) {
    const retained = [...new Set(next.ids)].filter(id => ids.includes(id) && !tasks.get(id).completedAt);
    if (retained.length) return {day, ids, tomorrow:{day:next.day, ids:retained}};
  }
  return {day, ids};
}

// null rejects a stale or invalid edit. undefined explicitly clears the selection.
export function setDailyPriorities(deck, current, ids, expectedDay, now = new Date()) {
  if (expectedDay !== dayKey(now) || !Array.isArray(ids) || ids.length > 3 || new Set(ids).size !== ids.length) return null;
  if (!ids.length) return undefined;
  const previous = dailyPreferences(deck, current, now);
  const next = dailyPreferences(deck, {day: expectedDay, ids, tomorrow:previous?.tomorrow}, now);
  if (!next || next.ids.length !== ids.length) return null;
  if (deck.tasks.some(task => task.completedAt && ids.includes(task.id) && !previous?.ids.includes(task.id))) return null;
  return next;
}

export function toggleDailyCarry(deck, current, id, expectedDay, now = new Date()) {
  const daily = dailyPreferences(deck, current, now);
  if (!daily || daily.day !== expectedDay || !daily.ids.includes(id)
      || !deck.tasks.some(task => task.id === id && !task.completedAt && !task.deletedAt)) return null;
  const previous = daily.tomorrow?.ids ?? [];
  const ids = previous.includes(id) ? previous.filter(pick => pick !== id) : [...previous, id];
  if (ids.length) daily.tomorrow = {day:dayKey(plusDays(daily.day, 1)), ids};
  else delete daily.tomorrow;
  return daily;
}

function rescheduleBatchTask(task, day) {
  const previous = task.dueAt && date(task.dueAt);
  if (previous && dayKey(previous) === day) return;
  check(!task.scheduleLocked && !task.plannedBlocks.length, 'Use Smart schedule to unlock or reschedule blocks.');
  const clock = previous ? [previous.getHours(), previous.getMinutes(), previous.getSeconds()].map(pad).join(':') : '09:00';
  const dueAt = plannerInstant(day, clock);
  check(dueAt && plannerFits(task, dueAt), 'Check the plan date and local time.');
  applyOccurrenceMove(task, dueAt);
}

function batchState(deck) {
  return JSON.stringify([deck.tasks, deck.activeFocus, Intl.DateTimeFormat().resolvedOptions().timeZone]);
}

export function previewBatchEdit(deck, selection, field, value, busy = [], now = new Date(), focusUntil) {
  const stale = 'Check your selection and reopen Batch edit.';
  check(Array.isArray(selection) && selection.length && new Set(selection).size === selection.length, stale);
  check(['dueAt','direction','priority'].includes(field) && typeof value === 'string', stale);
  if (field === 'priority') check(priorities.includes(value), stale);
  if (field === 'direction') {
    value = value.trim();
    check(value.replaceAll('\u200b','').trim(), 'Enter a direction.');
  }
  const ids = new Set(selection);
  const projected = structuredClone(deck);
  const edits = [];
  for (let index = 0; index < projected.tasks.length; index++) {
    const task = projected.tasks[index];
    if (!ids.delete(task.id)) continue;
    check(!task.completedAt && !task.deletedAt && deck.activeFocus?.taskID !== task.id, stale);
    if (field === 'dueAt') rescheduleBatchTask(task, value);
    else task[field] = value;
    const before = deck.tasks[index][field];
    if (task[field] !== before) edits.push({task, before});
  }
  check(!ids.size, stale);
  check(edits.length, 'No changes to apply.');
  if (field === 'dueAt') for (const edit of edits) {
    const {task} = edit;
    edit.repeats = repeatMoveReview(projected, task, task.dueAt, busy, now, focusUntil);
    edit.overlap = plannerConflicts(projected, task, task.dueAt).length > 0;
    edit.late = !!task.deadlineDay && deadlineReference(task) > task.deadlineDay;
    edit.calendarOverlap = calendarOverlap(busy, task.dueAt, task.estimatedMinutes);
  }
  return {original:batchState(deck), selection:[...selection], field, value, edits};
}

export function applyBatchEdit(deck, preview, busy = [], now = new Date(), focusUntil) {
  const stale = 'Check your selection and reopen Batch edit.';
  check(preview?.original === batchState(deck), stale);
  const verified = previewBatchEdit(deck, preview.selection, preview.field, preview.value, busy, now, focusUntil);
  check(JSON.stringify(verified.edits) === JSON.stringify(preview.edits), stale);
  const replacements = new Map(verified.edits.map(edit => [edit.task.id, edit.task]));
  deck.tasks = deck.tasks.map(task => replacements.get(task.id) ?? task);
}

export function dailyReview(deck, daily, now = new Date()) {
  const day = dayKey(now);
  const {start, end} = plannerBounds(day);
  const tasks = new Map(deck.tasks.map(task => [task.id, task]));
  const top = (dailyPreferences(deck, daily, now)?.ids ?? []).map(id => tasks.get(id));
  const open = tasksFor(deck, 'all', now);
  const overdue = open.filter(task => task.dueAt && dayKey(lastPlanStart(task)) < day);
  const pastDeadline = open.filter(task => task.deadlineDay && task.deadlineDay < day);
  const deadlines = open.filter(task => task.deadlineDay === day);
  const planned = tasksFor(deck, 'today', now);
  const tomorrowIDs = open.filter(task => !task.scheduleLocked && task.dueAt && dayKey(lastPlanStart(task)) <= day && task.id !== deck.activeFocus?.taskID)
    .map(task => task.id);
  const completed = tasksFor(deck, 'completed', now).filter(task => dayKey(task.completedAt) === day);

  // Use the activity chart's day clipping and fractional rounding. Zero is distinct from no record.
  const groups = new Map();
  function group(record) {
    if (!groups.has(record.taskID)) groups.set(record.taskID, {title: record.taskTitle, focusSessions: []});
    return groups.get(record.taskID);
  }
  for (const session of deck.focusSessions) {
    const from = Date.parse(session.startedAt), to = Date.parse(session.endedAt);
    if (from < end && (to > start || from === start)) group(session).focusSessions.push(session);
  }
  if (deck.activeFocus?.runningSince && Date.parse(deck.activeFocus.runningSince) <= +date(now)) {
    group(deck.activeFocus).activeFocus = deck.activeFocus;
  }
  const focus = new Map();
  let seconds = 0;
  for (const [id, records] of groups) {
    const actual = focusedSeconds(records, day, now);
    focus.set(id, actual);
    seconds += actual;
  }
  function detail(id) {
    const task = tasks.get(id);
    return {id, title: task?.title ?? groups.get(id).title, estimate: task?.estimatedMinutes ?? null,
      actual: focus.get(id) ?? null, archived: !task || !!task.deletedAt};
  }
  const done = completed.map(task => detail(task.id));
  const finished = new Set(done.map(row => row.id));
  const other = [...focus.keys()].filter(id => !finished.has(id)).map(detail).sort((a,b) => b.actual - a.actual);
  return {day, top, open, overdue, pastDeadline, deadlines, planned, plan: budget(deck, now), tomorrowIDs, done, other, seconds};
}

// Natural phrases use the same local calendar validation as explicit @ tokens.
// Leave uncertain lines intact instead of silently selecting one interpretation.
function quickNumber(raw) {
  if (/^[0-9]+$/.test(raw)) return Number(raw);
  const value = raw.replaceAll('两', '二').replaceAll('〇', '零');
  const digit = char => '零一二三四五六七八九'.indexOf(char);
  if (value.length === 1 && value !== '十') return digit(value);
  if (/^零[一二三四五六七八九]$/.test(value)) return digit(value[1]);
  const parts = /^([一二三四五六七八九]?)十([一二三四五六七八九]?)$/.exec(value);
  return parts ? (parts[1] ? digit(parts[1]) : 1) * 10 + digit(parts[2]) : -1;
}

function phraseSchedule(zh, en, now) {
  const day = zh ? zh[1] : en[2].toLowerCase();
  const earliest = zh ? !!zh[7] : /^(available|not before|earliest start)/i.test(en[1]);
  const deadline = zh ? !!zh[2] : !!en[1] && !earliest;
  const period = zh ? zh[3] : en[5]?.toLowerCase();
  const hourText = zh ? zh[4] : en[3] ?? en[6];
  const minuteText = zh ? zh[5]?.replace(/分$/, '') ?? zh[6] : en[4] ?? en[7];
  let hour = hourText ? quickNumber(hourText) : earliest ? 0 : 9;
  const minute = minuteText === '半' ? 30 : minuteText ? quickNumber(minuteText) : 0;
  if (period) {
    if (hour < 1 || hour > 12) return null;
    if (['下午','晚上','pm'].includes(period)) hour = hour % 12 + 12;
    else if (period === '中午') { if (hour < 11) hour += 12; }
    else hour %= 12;
  }
  if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;

  let offset = 0, recurrence;
  if (['明天','tomorrow'].includes(day)) offset = 1;
  else if (['后天','day after tomorrow'].includes(day)) offset = 2;
  else if (['每天','every day'].includes(day)) recurrence = 'daily';
  else if (['每工作日','每个工作日','every weekday'].includes(day)) recurrence = 'weekdays';
  else if (!['今天','today'].includes(day)) {
    const names = ['monday','tuesday','wednesday','thursday','friday','saturday','sunday'];
    const target = zh ? '一二三四五六日'.indexOf(day.at(-1).replace('天','日')) : names.indexOf(day.split(' ').at(-1));
    if (target < 0) return null;
    offset = target - (date(now).getDay() + 6) % 7;
    if (/^(下|next )/.test(day)) offset += 7;
    if (/^(每|every )/.test(day)) { recurrence = 'weekly'; if (offset < 0) offset += 7; }
  }
  if (deadline && (recurrence || hourText || earliest)) return null;
  if (earliest && (recurrence || (zh?.[7] === '后' && !hourText))) return null;
  for (let attempt = 0; attempt < 4; attempt++) {
    const target = plusDays(now, offset);
    if (recurrence === 'weekdays' && [0,6].includes(target.getDay())) { offset++; continue; }
    const key = dayKey(target);
    if (deadline) return {deadlineDay:key};
    const dueAt = quickToken('@' + key + '/' + pad(hour) + ':' + pad(minute), now)?.[1];
    if (!dueAt) return null;
    if (earliest) return {availableAt:dueAt,isInbox:true};
    if (!recurrence || Date.parse(dueAt) > +date(now)) return recurrence ? {dueAt, recurrence} : {dueAt};
    offset += recurrence === 'weekly' ? 7 : 1;
  }
  return null;
}

export function parseQuickEntry(raw, now = new Date()) {
  const title = raw.trim();
  if (!title || title.length > 1024) return parseQuickTokens(raw, now);
  const literal = {title, estimatedMinutes:null, direction:null, priority:null, dueAt:null, isInbox:false, hasTokens:false};
  let remainder = title, ambiguous = false;
  function take(pattern) {
    const matches = [...remainder.matchAll(pattern)];
    if (matches.length > 1) ambiguous = true;
    if (matches.length !== 1) return null;
    const match = matches[0];
    const tail = remainder.slice(match.index + match[0].length);
    match.tail = tail.trimStart();
    remainder = remainder.slice(0, match.index) + ' ' + tail;
    return match;
  }
  const reminder = take(/(?:^|\s)(?:提前\s*([0-9]{1,4})\s*(分钟|小时)\s*提醒|remind(?: me)?\s+([0-9]{1,4})\s*(minutes?|mins?|hours?|hrs?)\s+before)(?=\s|$)/ig);
  const zh = take(/(?:^|\s)(今天|明天|后天|(?:本|这|下|每)周[一二三四五六日天]|每天|每个?工作日)(之前|前|截止)?(?:\s*(早上|上午|下午|晚上|中午|凌晨)?\s*([0-9]{1,2}|[零〇一二两三四五六七八九十]{1,3})(?:点(半|(?:[0-9]{1,2}|[零〇一二两三四五六七八九十]{1,3})分)?|[:：]([0-9]{2})))?(之后才能开始|之后可以开始|之后可开始|后才能开始|后可以开始|后才可开始|后可开始|起可开始|才能开始|才可开始|之后|以后|后(?!天))?/ig);
  const en = take(/(?:^|\s)(?:(by|before|due(?: on)?|deadline(?: on)?|available(?:\s+(?:from|after))?|not before|earliest start)\s+)?(today|tomorrow|day after tomorrow|every day|every weekday|(?:every|this|next) (?:monday|tuesday|wednesday|thursday|friday|saturday|sunday))(?:\s+(?:at\s+)?([0-9]{1,2})(?::([0-9]{2}))?\s*(am|pm)|\s+(?:at\s+)?([0-9]{1,2}):([0-9]{2}))?(?=\s|$)/ig);
  const estimate = take(/(?:^|\s)(?:预计|用时|for\s+)?([0-9]{1,4})\s*(分钟|小时|hours?|hrs?|minutes?|mins?)(?=\s|$)/ig);
  const priority = take(/(?:^|\s)(高优先级|紧急|普通优先级|high priority|urgent|normal priority)(?=\s|$)/ig);
  if (ambiguous || (zh && en)) return literal;
  if (!reminder && !zh && !en && !estimate && !priority) return parseQuickTokens(raw, now);
  const words = remainder.trim().split(/\s+/);
  const tokens = words.map(word => quickToken(word, now));
  if (!remainder.trim() || tokens.every(Boolean)) return literal;
  const seen = field => tokens.some(token => token?.[0] === field);
  const entry = parseQuickTokens(words.join(' '), now);
  const duration = (n, unit) => Number(n) * (/^(小时|h)/i.test(unit) ? 60 : 1);
  if (zh || en) {
    if (/^(?:之前|截止|前|后|早上|上午|下午|晚上|中午|凌晨|今天|明天|后天|(?:本|这|下|每)周|[、，,至和-](?:周|[一二三四五六日天])|[0-9]+[:：点]|[零〇一二两三四五六七八九十]+点|[:：]|(?:或|和|至|到|[-~])(?:今天|明天|后天|上午|下午|中午|晚上|凌晨|[0-9零一二两三四五六七八九十])|(?:at|or|and|to|after|before|until|by|from)\s+(?:at\s+)?[0-9]|[0-9]+\s*(?:am|pm)\b|(?:and|or|to)\s+(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday))/i.test((zh ?? en).tail)) return literal;
    const schedule = phraseSchedule(zh, en, now);
    if (!schedule || ((schedule.dueAt || schedule.availableAt) && seen('dueAt'))) return literal;
    Object.assign(entry, schedule);
    if (schedule.deadlineDay && !entry.dueAt) entry.isInbox = true;
  }
  if (estimate) {
    const minutes = duration(estimate[1], estimate[2]);
    if (seen('estimatedMinutes') || !validEstimate(minutes)) return literal;
    entry.estimatedMinutes = minutes;
  }
  if (priority) {
    if (seen('priority')) return literal;
    const text = priority[1].toLowerCase();
    entry.priority = ['高优先级','high priority'].includes(text) ? 'important' :
      ['紧急','urgent'].includes(text) ? 'urgent' : 'normal';
  }
  if (reminder) {
    const lead = duration(reminder[1] ?? reminder[3], reminder[2] ?? reminder[4]);
    if (!entry.dueAt || !validEstimate(lead)) return literal;
    const stamp = iso(new Date(Date.parse(entry.dueAt) - lead * 60000));
    if (stamp < '1583-01-01T00:00:00Z') return literal;
    entry.reminderAt = stamp;
  }
  entry.hasTokens = true;
  return entry;
}

// An ambiguous phrase stays literal. Do not silently book the current list's
// default time if the title still contains an unresolved calendar expression.
export function unresolvedQuickTime(entry) {
  return !entry.isInbox && !entry.dueAt && !entry.availableAt && !entry.deadlineDay &&
    /(?:^|\s)(?:@(?:today|tomorrow|今天|明天|\d{4}-)|今天|明天|后天|(?:本|这|下|每)周|每天|每个?工作日|(?:today|tomorrow|day after tomorrow|every day|every weekday|(?:every|this|next) (?:monday|tuesday|wednesday|thursday|friday|saturday|sunday))\b)/i.test(entry.title);
}

export function correctQuickTime(entry, choice) {
  if (choice === 'clear') return {...entry,dueAt:null,availableAt:null,isInbox:true,
    deadlineDay:null,recurrence:'none',reminderAt:null};
  if (choice === 'noReminder') return {...entry,reminderAt:null};
  if (choice === 'noDeadline') return {...entry,deadlineDay:null};
  const stamp = entry.dueAt ?? entry.availableAt;
  if (!stamp || entry.reminderAt || entry.deadlineDay || (entry.recurrence && entry.recurrence !== 'none')) return entry;
  if (choice === 'plan') return {...entry,dueAt:stamp,availableAt:null,isInbox:false};
  if (choice === 'earliest') return {...entry,availableAt:stamp,dueAt:null,isInbox:true};
  return entry;
}

export function quickTemplates(lines) {
  if (!Array.isArray(lines)) return [];
  const valid = lines.filter(line => typeof line === 'string' && line.length <= 1024 && line.trim());
  return [...new Set(valid.map(line => line.trim()))].slice(0, 20);
}

// Keep only busy times. Never process alarms, links, attendees or descriptions.
export const calendarFileLimit = 2 * 1024 * 1024;
const calendarLimit = 10000;

export function calendarBusy(intervals, bounds) {
  const result = [];
  for (const span of intervals.slice().sort((a,b) => a.startAt.localeCompare(b.startAt))) {
    const start = Math.max(bounds.start, Date.parse(span.startAt));
    const end = Math.min(bounds.end, Date.parse(span.endAt));
    if (!(start < end)) continue;
    const previous = result.at(-1);
    if (previous && Date.parse(previous.endAt) >= start) {
      if (Date.parse(previous.endAt) < end) previous.endAt = iso(new Date(end));
    } else result.push({startAt:iso(new Date(start)), endAt:iso(new Date(end))});
  }
  return result;
}

function calendarLine(value) {
  const encoder = new TextEncoder();
  let bytes = 0, result = '';
  for (const ch of value) {
    const size = encoder.encode(ch).length;
    if (bytes + size > 75) { result += '\r\n '; bytes = 1; }
    result += ch;
    bytes += size;
  }
  return result;
}

export function exportCalendar(deck, bounds, titles = false, now = new Date()) {
  const stamp = value => iso(value).replaceAll('-','').replaceAll(':','');
  const lines = ['BEGIN:VCALENDAR','VERSION:2.0','PRODID:-//TaskDeck//Plan//EN','CALSCALE:GREGORIAN'];
  let count = 0;
  for (const task of deck.tasks.filter(scheduled)) {
    for (const part of scheduleParts(task)) {
      const {from,to} = spanOf(part);
      if (from >= bounds.end || to <= bounds.start || from < Date.UTC(1583,0,1) || to >= 253402300800000) continue;
      const summary = titles ? task.title.replace(/([\\;,])/g,'\\$1').replace(/\r\n?|\n/g,'\\n')
        .replace(/[\u0000-\u001f\u007f-\u009f]/g,'') : 'TaskDeck';
      lines.push('BEGIN:VEVENT','UID:'+newID()+'@taskdeck.local','DTSTAMP:'+stamp(now),
        'DTSTART:'+stamp(part.startAt),'DTEND:'+stamp(new Date(to)),'SUMMARY:'+summary,'END:VEVENT');
      count++;
    }
  }
  if (!count) return null;
  lines.push('END:VCALENDAR');
  return lines.map(calendarLine).join('\r\n')+'\r\n';
}

function calendarWall(field) {
  const match = /^(\d{4})(\d\d)(\d\d)(?:T(\d\d)(\d\d)(\d\d)(Z)?)?$/.exec(field.value);
  if (!match || Number(match[1]) < 1583) throw new RangeError();
  const [,year,month,day,hour,minute,second,utc] = match;
  const label = year+'-'+month+'-'+day+'T'+(hour ? hour+':'+minute+':'+second : '00:00:00')+'Z';
  const stamp = Date.parse(label);
  if (!Number.isFinite(stamp) || iso(new Date(stamp)) !== label) throw new RangeError();
  const allDay = hour == null;
  if ((field.type && field.type !== (allDay ? 'DATE' : 'DATE-TIME')) ||
      (field.zone && (allDay || utc))) throw new RangeError();
  return {stamp, allDay, zone:field.zone, utc:!!utc};
}

// Resolve named zones without changing the computer's time zone. Check both
// adjacent offsets on transition days and take the first repeated minute.
function calendarInstant(wall, days, formats) {
  const stamp = wall.stamp + days * 86400000;
  const target = new Date(stamp);
  if (!Number.isFinite(stamp) || target.getUTCFullYear() > 9999) throw new RangeError();
  if (wall.utc) return stamp;
  if (!wall.zone) {
    const local = new Date(iso(target).slice(0,-1));
    if (+local - local.getTimezoneOffset()*minuteMS !== stamp) throw new RangeError();
    return +local;
  }
  if (!formats.has(wall.zone)) {
    if (formats.size >= 64) throw new RangeError();
    formats.set(wall.zone, new Intl.DateTimeFormat('en-GB', {
      timeZone:wall.zone, year:'numeric', month:'2-digit', day:'2-digit',
      hour:'2-digit',minute:'2-digit',second:'2-digit',hourCycle:'h23'
    }));
  }
  function projected(instant) {
    const parts = Object.fromEntries(formats.get(wall.zone).formatToParts(instant).map(p => [p.type,p.value]));
    return Date.UTC(+parts.year,+parts.month-1,+parts.day,+parts.hour,+parts.minute,+parts.second);
  }
  for (const sample of [stamp - 86400000,stamp,stamp + 86400000]) {
    const instant = stamp - (projected(sample) - sample);
    if (projected(instant) === stamp) return instant;
  }
  throw new RangeError();
}

function calendarOccurrences(event, formats, budget) {
  if (event.EXDATE || event.RDATE || event['RECURRENCE-ID'] || event.invalid || !event.DTSTART ||
      (event.DTEND && event.DURATION)) throw new RangeError();
  const start = calendarWall(event.DTSTART);
  const finish = event.DTEND && calendarWall(event.DTEND);
  if (finish && finish.allDay !== start.allDay) throw new RangeError();
  let extraDays = start.allDay ? 1 : 0, seconds = 0;
  if (event.DURATION) {
    const match = /^P(?:(\d{1,5})W|(?:(\d{1,5})D)?(?:T(?:(\d{1,5})H)?(?:(\d{1,5})M)?(?:(\d{1,5})S)?)?)$/.exec(event.DURATION.value);
    if (!match) throw new RangeError();
    extraDays = Number(match[1] || 0)*7 + Number(match[2] || 0);
    seconds = Number(match[3] || 0)*3600 + Number(match[4] || 0)*60 + Number(match[5] || 0);
    if (start.allDay && seconds) throw new RangeError();
  }
  let count = 1, step = 1, until = Infinity;
  if (event.RRULE) {
    const fields = event.RRULE.value.toUpperCase().split(';').map(v => v.split('='));
    const rule = Object.fromEntries(fields);
    if (fields.length !== Object.keys(rule).length || fields.some(([k]) => !['FREQ','INTERVAL','COUNT','UNTIL'].includes(k)) ||
        !['DAILY','WEEKLY'].includes(rule.FREQ) || !!rule.COUNT === !!rule.UNTIL) throw new RangeError();
    step = Number(rule.INTERVAL ?? 1) * (rule.FREQ === 'DAILY' ? 1 : 7);
    count = Number(rule.COUNT ?? 1001);
    if (!Number.isSafeInteger(step) || step < 1 || !Number.isSafeInteger(count) || count < 1 || count > 1001) throw new RangeError();
    if (rule.UNTIL) until = calendarInstant(calendarWall({value:rule.UNTIL}),0,formats);
  }
  const result = [];
  for (let n = 0; n < count; n++) {
    if (--budget.left < 0) throw new RangeError();
    const offset = n * step;
    const from = calendarInstant(start,offset,formats);
    if (from > until) break;
    const to = finish ? calendarInstant(finish,offset,formats)
      : calendarInstant(start,offset + extraDays,formats) + seconds * 1000;
    if (!(to > from) || to >= 253402300800000 || n === 1000) throw new RangeError();
    result.push({startAt:iso(new Date(from)), endAt:iso(new Date(to))});
  }
  return result;
}

export function parseCalendar(source) {
  check(typeof source === 'string' && new TextEncoder().encode(source).length <= calendarFileLimit,
    'Choose an iCalendar file up to 2 MB.');
  const lines = source.replace(/^\uFEFF/,'').replace(/\r\n?|\n/g,'\n').replace(/\n[ \t]/g,'').trim().split('\n');
  const invalid = 'Choose a valid iCalendar file.';
  check(lines[0]?.toUpperCase() === 'BEGIN:VCALENDAR' && lines.at(-1)?.toUpperCase() === 'END:VCALENDAR',invalid);
  const formats = new Map(), intervals = [], budget = {left:calendarLimit};
  let event, skipped = 0, nested = 0;
  for (const line of lines) {
    const divider = line.indexOf(':');
    if (divider <= 0) continue;
    const [key,...params] = line.slice(0,divider).split(';');
    const name = key.toUpperCase(), value = line.slice(divider+1);
    if (name === 'BEGIN' && value.toUpperCase() === 'VEVENT') {
      check(!event, invalid);
      event = Object.create(null);
      continue;
    }
    if (!event) continue;
    if (name === 'BEGIN') { nested++; continue; }
    if (name === 'END' && nested) { nested--; continue; }
    if (nested) continue;
    if (name === 'END' && value.toUpperCase() === 'VEVENT') {
      if (event.STATUS?.value.toUpperCase() !== 'CANCELLED' && event.TRANSP?.value.toUpperCase() !== 'TRANSPARENT') {
        try { intervals.push(...calendarOccurrences(event,formats,budget)); }
        catch { skipped++; }
      }
      check(budget.left >= 0, 'Too many calendar events. Export a shorter range.');
      event = null;
      continue;
    }
    if (!['DTSTART','DTEND','DURATION','TRANSP','STATUS','RRULE','EXDATE','RDATE','RECURRENCE-ID'].includes(name)) continue;
    if (event[name]) event.invalid = true;
    const param = prefix => params.find(p => p.toUpperCase().startsWith(prefix))?.slice(prefix.length).replace(/^"|"$/g,'');
    event[name] = {value,zone:param('TZID='), type:param('VALUE=')?.toUpperCase()};
  }
  check(!event, invalid);
  return {busy:calendarBusy(intervals, {start:-Infinity,end:Infinity}), skipped};
}

function weekBounds(now) {
  const monday = plusDays(dayKey(now), -((date(now).getDay()+6)%7));
  const key = days => dayKey(plusDays(monday, days));
  return {previous:key(-7), week:key(0), next:key(7)};
}

// Keep goal IDs local to the active workspace, outside imports and exports.
export function weeklyPreferences(deck, current, now = new Date()) {
  if (!current?.picks) return undefined;
  const dates = weekBounds(now);
  const tasks = new Map(deck.tasks.filter(task=>!task.deletedAt).map(task=>[task.id, task]));
  const picks = {};
  for (const key of Object.values(dates)) {
    const list = current.picks[key];
    if (!Array.isArray(list) || list.length > 3 || new Set(list).size !== list.length) continue;
    const visible = list.filter(id => {
      const task = tasks.get(id);
      return task && (!task.completedAt || (key === dates.week && dayKey(task.completedAt) >= dates.week));
    });
    if (visible.length) picks[key] = visible;
  }
  return Object.keys(picks).length ? {picks} : undefined;
}

export function toggleWeeklyGoal(deck, current, id, carry, expectedWeek, now = new Date()) {
  const {week, next} = weekBounds(now);
  const task = deck.tasks.find(task=>task.id === id && !task.deletedAt);
  const {picks} = weeklyPreferences(deck, current, now) ?? {picks:{}};
  const key = carry ? next : week;
  if (!task || week !== expectedWeek || (carry && !picks[week]?.includes(id))) return null;
  const ids = picks[key] ?? [];
  if (ids.includes(id)) {
    picks[key] = ids.filter(item=>item !== id);
    if (!carry && picks[next]) picks[next] = picks[next].filter(item=>item !== id);
  } else {
    if (task.completedAt || ids.length >= 3) return null;
    picks[key] = [...ids, id];
  }
  return weeklyPreferences(deck, {picks}, now);
}

function weeklyPlannedMinutes(task, week, next) {
  return scheduleParts(task).reduce((sum,part) => {
    const day = dayKey(part.startAt);
    return sum + (day >= week && day < next ? part.minutes : 0);
  },0);
}

function weeklySeconds(session, start, end) {
  const from = Date.parse(session.startedAt), to = Date.parse(session.endedAt);
  if (from === to) return from >= start && from < end ? session.durationSeconds : 0;
  if (from >= end || to <= start) return 0;
  const at = time => Math.floor(session.durationSeconds * (time - from) / (to - from));
  return at(Math.min(end,to)) - at(Math.max(start,from));
}

export function weeklyReview(deck, current, now = new Date()) {
  const {previous,week,next} = weekBounds(now);
  const picks = weeklyPreferences(deck,current,now)?.picks ?? {};
  const visible = deck.tasks.filter(task=>!task.deletedAt);
  const tasks = new Map(visible.map(task=>[task.id,task]));
  const goals = (picks[week] ?? []).map(id=>tasks.get(id));
  const upcoming = picks[next] ?? [];
  const unfinished = (picks[previous] ?? []).filter(id=>!picks[week]?.includes(id)).map(id=>tasks.get(id));
  const groups = new Map();
  function group(name) {
    if (name === '未分类') name = '';
    if (!groups.has(name)) groups.set(name, {name, plannedMinutes:0, focusSeconds:0});
    return groups.get(name);
  }
  for (const task of visible) {
    const minutes = weeklyPlannedMinutes(task,week,next);
    if (minutes) group(task.direction).plannedMinutes += minutes;
  }
  const boundaries = Array.from({length:29}, (_,index) => {
    const day = dayKey(plusDays(week, Math.floor(index/4)));
    return +new Date(day+'T'+pad((index%4)*6)+':00:00');
  });
  const last = new Map(), periods = [0,0,0,0];
  for (const session of deck.focusSessions) {
    if (session.durationSeconds > 0) last.set(session.taskID, Math.max(Date.parse(session.endedAt), last.get(session.taskID) ?? -Infinity));
    const seconds = weeklySeconds(session,boundaries[0],boundaries.at(-1));
    if (!seconds) continue;
    group(session.direction).focusSeconds += seconds;
    for (let i=0; i<28; i++) periods[i%4] += weeklySeconds(session,boundaries[i],boundaries[i+1]);
  }
  const directions = [...groups.values()].sort((a,b)=>b.plannedMinutes-a.plannedMinutes || b.focusSeconds-a.focusSeconds || a.name.localeCompare(b.name));
  const trends = [-3,-2,-1,0].map(number=>{
    const start = dayKey(plusDays(week,number*7)), end = dayKey(plusDays(week,number*7+7));
    const done = visible.filter(task=>task.completedAt && dayKey(task.completedAt) >= start && dayKey(task.completedAt) < end);
    const review = estimateReview(done, deck.focusSessions);
    let dated = 0, late = 0;
    for (const task of done) {
      const target = task.deadlineDay || reviewPlanDay(task);
      if (!target) continue;
      dated++;
      if (dayKey(task.completedAt) > target) late++;
    }
    return {start, tracked:review.tracked, delta:review.totals?.deltaPercent ?? null, dated, late};
  });
  const today = dayKey(now);
  const cutoff = +date(dayKey(plusDays(today,-13)));
  const stale = tasksFor(deck,'all',now).filter(task=>task.id !== deck.activeFocus?.taskID && Date.parse(task.createdAt) < cutoff
    && (last.get(task.id) ?? -Infinity) < cutoff && (!task.dueAt || dayKey(lastPlanStart(task)) <= today));
  return {week, goals, upcoming, unfinished, directions, periods, trends, stale};
}

// Optional fields can be absent from either archive. Compare in both directions.
export function differingMergeFields(local, incoming) {
  return [...new Set([...Object.keys(local), ...Object.keys(incoming)])]
    .filter(key => JSON.stringify(local[key]) !== JSON.stringify(incoming[key]));
}

// No common ancestor is recorded. Keep independent choices explicit, and move
// the entire plan (including completion and its successor) from a single side.
const mergeTaskGroups = {
  title:['title'], notes:['notes'], priority:['priority'], direction:['direction'], subtasks:['subtasks'],
  plan:['estimatedMinutes','originalEstimatedMinutes','dueAt','plannedBlocks','scheduleLocked','deadlineDay',
    'reminderEnabled','reminderAt','recurrence','recurrenceInterval','recurrenceFromCompletion',
    'seriesTiming','project','recurrenceAnchorDay','recurrenceOriginAt','availableAt','completedAt','generatedNextTaskID']
};

function mergeGroups(key, field, here, incoming, differences) {
  const whole = [{key, part:'record', fields:differences}];
  if (field !== 'tasks' || here.deletedAt || incoming.deletedAt) return whole;
  const groups = [];
  for (const [part,related] of Object.entries(mergeTaskGroups)) {
    const fields = related.filter(name => differences.includes(name));
    if (fields.length) groups.push({key:key + '/' + part, part, fields});
  }
  // Identity mismatches and future schema fields require a whole-record choice.
  if (groups.flatMap(group => group.fields).length !== differences.length) return whole;
  if (groups.length === 1) groups[0].key = key;
  return groups;
}

function resolveMergeRecord(conflict, choices) {
  const {key, here, incoming, groups} = conflict;
  const whole = choices.get(key);
  const warning = 'Choose a version for every field group or record.';
  if (whole != null) {
    check(whole === 'local' || whole === 'file', warning);
    check(groups.length === 1 || !groups.some(group => choices.has(group.key)), warning);
    return {row:whole === 'file' ? incoming : here, local:whole === 'local', file:whole === 'file'};
  }
  let local = false, file = false;
  const row = structuredClone(here);
  for (const group of groups) {
    const choice = choices.get(group.key);
    check(choice === 'local' || choice === 'file', warning);
    if (choice === 'local') { local = true; continue; }
    file = true;
    for (const name of group.fields) {
      if (Object.hasOwn(incoming, name)) row[name] = structuredClone(incoming[name]);
      else delete row[name];
    }
  }
  return {row, local, file};
}

// Compare shared project metadata only once. Membership and prerequisites
// stay with each task's plan, even if another source supplies the deadline.
function mergeProjectHeaders(local, file) {
  const headers = tasks => new Map(tasks.filter(t => t.project).map(t => [t.project.id,t.project]));
  const here = headers(local), changes = [];
  for (const [id, incoming] of headers(file)) {
    const prior = here.get(id);
    if (prior && (incoming.name !== prior.name || incoming.deadlineAt !== prior.deadlineAt))
      changes.push({id,key:'project-'+id,here:prior,incoming});
  }
  return changes;
}

function missingProjectLinks(tasks, additions) {
  const candidates = new Map(additions.map(t => [t.id,t]));
  const records = new Map(tasks.map(t => [t.id,t]));
  const missing = [], include = new Set();
  for (const task of tasks) {
    if (task.deletedAt || !task.project) continue;
    for (const id of task.project.requires) {
      const prior = records.get(id), skipped = candidates.get(id);
      if (prior && !prior.deletedAt && prior.project?.id === task.project.id) continue;
      missing.push({task:task.title,prior:prior?.title ?? skipped?.title ?? id.slice(0,8)});
      if (!prior && skipped && !skipped.deletedAt && skipped.project?.id === task.project.id) include.add(id);
    }
  }
  // Selecting an omitted prerequisite can reveal another omitted ancestor.
  for (const id of include) {
    const item = candidates.get(id);
    for (const key of item.project.requires) {
      const prior = candidates.get(key);
      if (!records.has(key) && prior && !prior.deletedAt && prior.project?.id === item.project.id) include.add(key);
    }
  }
  return {missing,include};
}

export function reviewMergeProjects(current, preview, choices, excluded = new Set()) {
  const edits = new Map();
  for (const c of preview.conflicts) {
    if (c.field !== 'tasks') continue;
    const part = c.groups.find(g => g.part === 'record' || g.part === 'plan');
    if ((choices.get(c.key) || (part && choices.get(part.key))) === 'file') edits.set(c.here.id,c.incoming);
  }
  const tasks = current.deck.tasks.map(t=>edits.get(t.id) ?? t)
    .concat(preview.additions.tasks.filter(t => !excluded.has('tasks-'+t.id)));
  return missingProjectLinks(tasks,preview.additions.tasks);
}

// A shared file contains personal records only. A missing record is never a
// deletion: only an explicit choice of a task with deletedAt moves it to Trash.
export function previewFileMerge(current, source) {
  const file = parseDeck(source);
  const raw = JSON.parse(source);
  check(!Array.isArray(raw) && raw.exportedAt && raw.tasks.every(task =>
    task.id && task.createdAt && (task.subtasks ?? []).every(step => step.id && step.createdAt)),
    'Use a TaskDeck export with stable task and step IDs and creation dates.');
  iso(raw.exportedAt);
  check(!current.deck.activeFocus && !file.activeFocus,
    'Finish running or paused timers on both devices before sharing.');
  const sampleIDs = new Set(current.samples);
  const sampleHistory = new Set(current.deck.focusSessions.filter(s => sampleIDs.has(s.taskID)).map(s => s.id));
  check(!file.tasks.some(t => sampleIDs.has(t.id)) &&
    !file.focusSessions.some(s => sampleIDs.has(s.taskID) || sampleHistory.has(s.id)),
    'This file shares an ID with sample data. Remove the samples before merging.');
  const conflicts = [], additions = {};
  let identical = 0, localOnly = 0;
  // Parse both sides with the same defaults and precision. Property order in raw
  // JSON and uppercase Swift UUIDs must not create artificial conflicts.
  const local = parseDeck(serializeDeck(current.deck));
  const projectChanges = mergeProjectHeaders(local.tasks.filter(t => !sampleIDs.has(t.id)),file.tasks);
  for (const field of ['tasks', 'focusSessions']) {
    const records = local[field].filter(row => !sampleIDs.has(field === 'tasks' ? row.id : row.taskID));
    const byID = new Map(records.map(row => [row.id, row]));
    additions[field] = [];
    for (const incoming of file[field]) {
      const here = byID.get(incoming.id);
      if (!here) { additions[field].push(incoming); continue; }
      const normalized = here.project && here.project.id === incoming.project?.id
        ? {...incoming,project:{...incoming.project,name:here.project.name,deadlineAt:here.project.deadlineAt}} : incoming;
      const differences = differingMergeFields(here, normalized);
      if (!differences.length) { identical++; continue; }
      const key = field + '-' + incoming.id;
      conflicts.push({key, field, here, incoming, differences, groups:mergeGroups(key,field,here,incoming,differences)});
    }
    localOnly += records.length - (file[field].length - additions[field].length);
  }
  return {snapshot: JSON.stringify(current), file, source, additions, conflicts, projectChanges, identical, localOnly};
}

// Ignore overlaps already present together in either archive. Show warnings
// for unchecked additions as well as file-side choices replacing a local row.
export function mergeHistoryWarnings(current, preview, choices = new Map()) {
  const local = current.deck.focusSessions, file = preview.file.focusSessions;
  const samples = new Set(current.samples);
  const here = new Map(local.map(row => [row.id, row]));
  const there = new Map(file.map(row => [row.id, row]));
  const chosen = id => choices.get('focusSessions-' + id) === 'file';
  const differs = (row, other) => row.endedAt > row.startedAt &&
    (row.startedAt !== other?.startedAt || row.endedAt !== other?.endedAt);
  const retained = local.filter(row => !samples.has(row.taskID) && differs(row,there.get(row.id)) &&
    (!there.has(row.id) || !chosen(row.id))).sort((a,b) => a.startedAt.localeCompare(b.startedAt));
  const incoming = file.filter(row => differs(row,here.get(row.id)) &&
    (!here.has(row.id) || chosen(row.id))).sort((a,b) => a.endedAt.localeCompare(b.endedAt));
  // Scan file rows in end-time order. Every local interval starting before
  // that bound can be checked once, even with nested sessions in one archive.
  const key = row => [row.taskID,row.startedAt,row.endedAt].join('/');
  const exact = new Map(), warnings = new Map();
  let index = 0, latest;
  for (const row of incoming) {
    while (index < retained.length && retained[index].startedAt < row.endedAt) {
      const other = retained[index++];
      exact.set(key(other),other);
      if (!latest || other.endedAt > latest.endedAt) latest = other;
    }
    if (!latest || latest.endedAt <= row.startedAt) continue;
    const match = exact.get(key(row));
    warnings.set(row.id,{incoming:row,local:match ?? latest,duplicate:!!match,replacing:here.has(row.id)});
  }
  return warnings;
}

// Two independently generated successors are additions, even when their
// shared parent is resolved explicitly. Never discard a successor or its edits.
function checkMergedSeries(local, file, merged) {
  const byID = new Map(local.map(task=>[task.id,task]));
  const result = new Map(merged.map(task=>[task.id,task]));
  const invalid = 'The selected repeat links form a cycle or share a successor. Review both copies.';
  const linked = new Set(), checked = new Set();
  for (const item of merged) {
    const next = item.generatedNextTaskID;
    if (!result.has(next)) continue;
    check(!linked.has(next), invalid);
    linked.add(next);
  }
  for (const head of merged) {
    if (linked.has(head.id)) continue;
    let item = head;
    while (item && !checked.has(item.id)) {
      checked.add(item.id);
      item = result.get(item.generatedNextTaskID);
    }
  }
  check(checked.size === merged.length, invalid);
  function openTask(id) {
    const visited = new Set();
    while (result.has(id) && !visited.has(id)) {
      visited.add(id);
      const item = result.get(id);
      if (!item.deletedAt && !item.completedAt) return id;
      id = item.generatedNextTaskID;
    }
    return null;
  }
  for (const incoming of file) {
    const here = byID.get(incoming.id), parent = result.get(incoming.id);
    if (!here || !parent || here.generatedNextTaskID === incoming.generatedNextTaskID) continue;
    const retained = parent.generatedNextTaskID;
    const other = retained === here.generatedNextTaskID ? incoming.generatedNextTaskID : here.generatedNextTaskID;
    const extra = openTask(other);
    if (!extra) continue;
    const current = openTask(retained);
    if ((current && current !== extra) ||
        (!retained && !parent.deletedAt && !parent.completedAt && parent.recurrence !== 'none')) {
      const error = new Error('Two open copies of a repeating task would remain. Keep the linked series or move the duplicate to Trash before merging.');
      error.taskTitle = parent.title;
      throw error;
    }
  }
}

// A partial merge is local only. Never turn unchecked rows into file deletions.
export function resolveFileMerge(current, preview, choices, writeBack = false, excluded = new Set(), fileInfo = {}) {
  check(preview.snapshot === JSON.stringify(current), 'The workspace changed. Review the shared file again.');
  const {file, source, additions, conflicts, localOnly} = preview;
  const deck = structuredClone(current.deck);
  let fileChanged = localOnly > 0;
  const partial = excluded.size > 0;
  let changed = false;
  for (const field of ['tasks', 'focusSessions']) {
    const edits = new Map();
    for (const conflict of conflicts.filter(item => item.field === field)) {
      const resolution = resolveMergeRecord(conflict, choices);
      if (resolution.local) fileChanged = true;
      if (resolution.file) { edits.set(conflict.incoming.id, resolution.row); changed = true; }
    }
    const selected = additions[field].filter(row => !excluded.has(field + '-' + row.id));
    if (selected.length) changed = true;
    deck[field] = deck[field].map(row => edits.get(row.id) ?? row).concat(selected);
  }
  const ids = new Set(current.samples);
  const headers = new Map();
  for (const item of preview.projectChanges) {
    const choice = choices.get(item.key);
    check(choice === 'file' || choice === 'local', 'Choose a source for each project name and deadline.');
    headers.set(item.id,choice === 'file' ? item.incoming : item.here);
    if (choice === 'file') changed = true;
    else fileChanged = true;
  }
  deck.tasks = deck.tasks.map(t => {
    const header = !ids.has(t.id) && headers.get(t.project?.id);
    return header ? {...t,project:{...t.project,name:header.name,deadlineAt:header.deadlineAt}} : t;
  });
  const tasks = deck.tasks.filter(t => !ids.has(t.id));
  const focusSessions = deck.focusSessions.filter(s => !ids.has(s.taskID));
  check(fileInfo.keepBlocked === true || !missingProjectLinks(tasks,additions.tasks).missing.length,
    'Review the missing prerequisites or confirm keeping these tasks blocked.');
  if (partial) {
    const skipped = new Set(additions.tasks.filter(t => excluded.has('tasks-' + t.id)).map(t => t.id));
    const selected = new Set(additions.tasks.filter(t => !skipped.has(t.id)).map(t => t.id));
    check(!tasks.some(t => skipped.has(t.generatedNextTaskID)) &&
      !file.tasks.some(t => skipped.has(t.id) && selected.has(t.generatedNextTaskID)),
      'Keep linked repeating tasks together or skip the entire chain.');
  }
  for (const [id, warning] of mergeHistoryWarnings(current, preview, choices)) {
    check(!warning.replacing && excluded.has('focusSessions-' + id),
      'Two devices recorded overlapping time. Correct the records before merging.');
  }
  checkMergedSeries(current.deck.tasks, file.tasks, tasks);
  // A step ID may only belong to one parent, including demo tasks.
  validateProjects(deck.tasks);
  unique(deck.tasks.flatMap(task => task.subtasks));
  const shared = {...file, tasks, focusSessions};
  if (!Object.hasOwn(JSON.parse(source), 'budgetMinutes')) delete shared.budgetMinutes;
  const output = serializeDeck(shared);
  parseDeck(output);
  if (partial) fileChanged = false;
  const updateFile = writeBack && fileChanged;
  const replacement = changed || updateFile ? replaceWorkspace(current, {...current, deck}) : structuredClone(current);
  if (updateFile) {
    // Save the exact selected file before opening a writer, even if the local
    // workspace is already up to date. Quota failure aborts both operations.
    check(!current.sharedOriginal || current.sharedOriginal.source === source || fileInfo.replaceOriginal === true,
      'Confirm replacement of the saved original before updating this shared file.');
    const name = typeof fileInfo.name === 'string' ? fileInfo.name.split(/[\\/]/).at(-1).slice(0,255) : '';
    replacement.sharedOriginal = {source, name, savedAt:iso(new Date())};
  }
  return {changed, updateFile, fileChanged, replacement, output: partial ? source : output};
}

export async function readSharedFile(file) {
  check(file.size <= 50 * 1024 * 1024, 'Expected a JSON document no larger than 50 MB.');
  return new TextDecoder('utf-8', {fatal: true, ignoreBOM: true}).decode(await file.arrayBuffer());
}

export async function verifySharedFile(handle, expected) {
  check(await readSharedFile(await handle.getFile()) === expected,
    'The shared file changed. Select it again and review the latest contents.');
}

export async function updateSharedFile(handle, expected, data, isCurrent) {
  let stream;
  try {
    await verifySharedFile(handle, expected);
    stream = await handle.createWritable({mode: 'exclusive'});
    await stream.write(data);
    // File System Access stages changes until close(). Recheck both revisions
    // after staging so a stale transfer can still be aborted without replacing.
    await verifySharedFile(handle, expected);
    check(isCurrent(), 'The workspace changed. Review the shared file again.');
    await stream.close();
  } catch (error) {
    if (stream) {
      try { await stream.abort(); } catch { /* The native stream may already be closed. */ }
    }
    throw error;
  }
}

// Create previews in isolation. Only selected rows are inserted, in one workspace change.
export function previewCapture(deck, raw, {templateID, direction = '', now = new Date()} = {}) {
  const key = title => title.trim().toLowerCase().normalize('NFC');
  // Compare parsed details. IDs, timestamps and the previous estimate are not user input.
  const details = task => JSON.stringify([
    task.direction.normalize('NFC'), task.notes.normalize('NFC'), task.estimatedMinutes, task.priority,
    task.dueAt, task.deadlineDay, task.scheduleLocked, task.plannedBlocks.map(p=>[p.startAt,p.minutes]),
    task.reminderEnabled, task.reminderAt, task.recurrence, task.recurrenceInterval, task.recurrenceAnchorDay,
    task.recurrenceOriginAt, task.seriesTiming, task.availableAt, task.recurrenceFromCompletion, task.subtasks.map(s=>[s.title.normalize('NFC'),!!s.completedAt])
  ]);
  const indexed = new Map();
  const inspect = task => {
    const title = key(task.title);
    const matches = indexed.get(title);
    const signature = task.completedAt ? null : details(task);
    const duplicate = !!matches?.has(signature);
    if (!matches) indexed.set(title,new Set());
    if (signature) indexed.get(title).add(signature);
    return {task, duplicate, sameTitle:!!matches};
  };
  for (const task of deck.tasks) if (!task.deletedAt) inspect(task);
  const row = fields => inspect(prepareTask(deck,fields,now,null));
  const original = JSON.stringify(deck.tasks);
  if (templateID) {
    const source = deck.tasks.find(task => task.id === templateID && !task.deletedAt);
    check(source && !/[\r\n\u0085\u2028\u2029]/u.test(raw), 'Choose an available task to copy.');
    const task = {title:raw.trim() || source.title, notes:source.notes, direction:source.direction,
      estimatedMinutes:source.estimatedMinutes, priority:source.priority, subtasks:source.subtasks.map(s=>s.title)};
    return {original, rows:[row(task)], usesTemplate:true};
  }
  const lines = raw.split(/[\r\n\u0085\u2028\u2029]/u).map(line=>line.trim()).filter(Boolean);
  check(lines.length && lines.length <= 100 && lines.every(line=>line.length <= 1024),
    'Use 1–100 lines of up to 1024 characters each.');
  const rows = lines.map(line => {
    const parsed = parseQuickEntry(line,now);
    return row({title:parsed.title, direction:parsed.direction ?? direction, priority:parsed.priority ?? 'normal',
      dueAt:parsed.dueAt ?? null, availableAt:parsed.availableAt ?? null, deadlineDay:parsed.deadlineDay ?? null, estimatedMinutes:parsed.estimatedMinutes ?? 25,
      reminderEnabled:!!parsed.reminderAt, reminderAt:parsed.reminderAt ?? null, recurrence:parsed.recurrence ?? 'none'});
  });
  return {original, rows, usesTemplate:false};
}

export function applyCapture(deck, preview, selected) {
  check(preview.original === JSON.stringify(deck.tasks),'Task list changed. Review the lines again.');
  const ids = new Set(selected);
  const tasks = preview.rows.map(row=>row.task).filter(task=>ids.has(task.id));
  check(tasks.length && tasks.length === ids.size && ids.size === selected.length &&
    deck.tasks.every(task=>!ids.has(task.id)), 'Review your selection before adding tasks.');
  deck.tasks.push(...structuredClone(tasks));
  return structuredClone(tasks);
}

export function undoCapture(deck, receipt, now = new Date()) {
  const stale = 'Nothing removed. Check the batch for changes or focus records.';
  check(receipt?.length,stale);
  const originals = new Map(receipt.map(task=>[task.id,task]));
  const members = deck.tasks.filter(task=>originals.has(task.id));
  check(members.length === receipt.length && originals.size === members.length &&
    members.every(task=>!task.deletedAt && JSON.stringify(task) === JSON.stringify(originals.get(task.id))) &&
    !originals.has(deck.activeFocus?.taskID) && !deck.focusSessions.some(record=>originals.has(record.taskID)), stale);
  const timestamp = iso(now);
  for (const task of members) task.deletedAt = timestamp;
}

// A week can be confirmed once. Persist its original local boundaries so later
// comparisons cover the same instants even after a daylight-saving transition.
function readCommitments(raw) {
  if (!Array.isArray(raw) || !raw.length || raw.length > 4) return undefined;
  const seen = new Set(), result = [];
  for (const row of raw) {
    if (!row || !plannerBounds(row.week) || !plannerBounds(row.savedDay) || seen.has(row.week)
      || !Number.isSafeInteger(row.start) || !Number.isSafeInteger(row.end)
      || row.end-row.start < 6*86400000 || row.end-row.start > 8*86400000
      || !Array.isArray(row.items)) return undefined;
    seen.add(row.week);
    const ids = new Set(), items = [];
    for (const item of row.items) {
      if (!item || typeof item.id !== 'string' || !uuidPattern.test(item.id)
          || ids.has(item.id) || !validEstimate(item.minutes)) return undefined;
      ids.add(item.id);
      items.push({id:item.id,minutes:item.minutes});
    }
    const {week,savedDay,start,end} = row;
    const snapshot = {week,savedDay,start,end,items};
    if (row.projects !== undefined) {
      if (!Array.isArray(row.projects)) return undefined;
      const assigned = new Set(), groups = new Set();
      snapshot.projects = [];
      for (const project of row.projects) {
        if (!project || typeof project.id !== 'string' || !uuidPattern.test(project.id) || groups.has(project.id) ||
            !Array.isArray(project.members) || !project.members.length || project.members.length > 128) return undefined;
        groups.add(project.id);
        try { if (!readReminder(project.deadlineAt)) return undefined; }
        catch { return undefined; }
        for (const member of project.members) {
          if (typeof member !== 'string' || !uuidPattern.test(member) || assigned.has(member)) return undefined;
          assigned.add(member);
        }
        snapshot.projects.push({id:project.id,deadlineAt:project.deadlineAt,members:[...project.members]});
      }
    }
    if (row.routines !== undefined) {
      if (!Array.isArray(row.routines)) return undefined;
      const dates = new Set();
      snapshot.routines = [];
      for (const entry of row.routines) {
        if (!entry || typeof entry.id !== 'string' || !uuidPattern.test(entry.id) || !validEstimate(entry.minutes)
            || !Number.isSafeInteger(entry.start) || !Number.isSafeInteger(entry.end)
            || start > entry.start || entry.start >= entry.end || entry.end > end) return undefined;
        const key = entry.id + '/' + entry.start;
        if (dates.has(key)) return undefined;
        dates.add(key);
        snapshot.routines.push({id:entry.id,start:entry.start,end:entry.end,minutes:entry.minutes});
      }
    }
    result.push(snapshot);
  }
  return result;
}

// Remove demo-only weeks so trying a sample plan cannot consume the one
// personal save for that week. Retain deliberate zero-minute commitments.
export function removeSampleHistory(workspace) {
  const ids = new Set(workspace.samples);
  workspace.interrupted = interruptions(workspace).filter(row => !ids.has(row.taskID));
  const history = readCommitments(workspace.commitments) ?? [];
  workspace.commitments = readCommitments(history.flatMap(row => {
    const items = row.items.filter(item => !ids.has(item.id));
    const routines = row.routines?.filter(item => !ids.has(item.id));
    const projects = row.projects?.map(project=>({...project,members:project.members.filter(id=>!ids.has(id))}))
      .filter(project=>project.members.length);
    return !items.length && !routines?.length && !projects?.length && (row.items.length || row.routines?.length || row.projects?.length)
      ? [] : [{...row,items,routines,projects}];
  }));
}

function plannedInWindow(deck, start, end) {
  const items = [];
  for (const task of deck.tasks) {
    if (task.deletedAt) continue;
    const minutes = scheduleParts(task).reduce((sum,p) => {
      const stamp = Date.parse(p.startAt);
      return sum + (stamp >= start && stamp < end ? p.minutes : 0);
    },0);
    if (minutes) items.push({id:task.id,minutes});
  }
  return items.sort((a,b)=>a.id.localeCompare(b.id));
}

// Repairs may move only started steps and their open successors. Use
// identical membership for the shared pool and each project's own forecast.
function deliveryRepairTargets(pending,instant,recorded) {
  const started = pending.filter(t=>Date.parse(t.dueAt) < instant);
  if (!started.some(t=>t.plannedBlocks.length || recorded.has(t.id) || spanOf(scheduleParts(t)[0]).to > instant))
    return new Set();
  const successors = new Map();
  for (const task of pending) {
    for (const prior of task.project.requires) {
      if (!successors.has(prior)) successors.set(prior,[]);
      successors.get(prior).push(task.id);
    }
  }
  const affected = new Set(started.map(t=>t.id));
  for (const id of affected) {
    for (const next of successors.get(id) ?? []) affected.add(next);
  }
  return affected;
}

// Compare project orders against one pool of minutes, without editing the deck.
export function compareProjectLoad(deck, ids, now, startMinute, endMinute, busy, rules, focusUntil, first = null) {
  const selected = new Set(ids), projects = new Map();
  for (const task of deck.tasks) {
    if (!task.completedAt && !task.deletedAt && selected.has(task.project?.id))
      projects.set(task.project.id, task.project);
  }
  const order = [...projects.values()].sort((a,b) =>
    Date.parse(a.deadlineAt)-Date.parse(b.deadlineAt) || (a.id < b.id ? -1 : 1));
  if (order.length < 2 || projects.size !== selected.size) return [];

  const preserved = new Set(), recorded = new Set(deck.focusSessions.map(s=>s.taskID));
  for (const project of order) {
    const pending = deck.tasks.filter(t=>!t.deletedAt && !t.completedAt && t.project?.id === project.id);
    const targets = deliveryRepairTargets(pending,+now,recorded);
    if (targets.size) for (const task of pending) if (!targets.has(task.id)) preserved.add(task.id);
  }

  function trial(sequence) {
    // Unselected and locked bookings still occupy time. Keep started work.
    const tasks = deck.tasks.map(t => {
      if (!selected.has(t.project?.id) || t.completedAt || t.deletedAt ||
          preserved.has(t.id) || t.scheduleLocked || t.id === deck.activeFocus?.taskID) return t;
      const kept = scheduleParts(t).filter(p => Date.parse(p.startAt) < +now);
      return {...t,dueAt:kept[0]?.startAt ?? null,plannedBlocks:kept};
    });
    const rows = [];
    for (const project of sequence) {
      for (let i=0; i<tasks.length; i++) {
        if (deck.tasks[i].project?.id === project.id) tasks[i] = deck.tasks[i];
      }
      const choice = deliveryForecast({...deck,tasks},project.id,now,startMinute,endMinute,busy,rules,focusUntil,true)[0];
      if (!choice?.finish || choice.reason) return {rows:[],shortage:null,failed:project,reason:choice?.reason ?? 'capacity'};
      rows.push({project,finish:choice.finish,shortage:choice.shortage});
      for (let i=0; i<tasks.length; i++) {
        const parts = choice.parts[tasks[i].id];
        if (parts?.length) tasks[i] = {...tasks[i],dueAt:parts[0].startAt,plannedBlocks:parts};
      }
    }
    return {rows,shortage:rows.reduce((sum,r)=>sum+r.shortage,0),failed:null,reason:null};
  }
  const base = trial(order);
  const delayed = base.rows.filter(r=>r.shortage>0).sort((a,b)=>b.shortage-a.shortage)[0]?.project;
  const lead = [base.failed,delayed,order.at(-1)].find(p=>p && p.id!==order[0].id);
  if (first && !projects.has(first)) return [];
  const budget = Math.max(2,Math.min(order.length<=5 ? 120 : 12,Math.floor(6000/(deck.tasks.length*order.length))));
  const signature = seq=>seq.map(p=>p.id).join(',');
  const tried = new Set([signature(order)]);
  let other;
  function consider(sequence) {
    const key = signature(sequence);
    if (tried.size >= budget || tried.has(key)) return;
    tried.add(key);
    const candidate = trial(sequence);
    if (!other || (candidate.shortage ?? Infinity) < (other.shortage ?? Infinity)) other = candidate;
  }
  function promote(project) {
    consider([project,...order.filter(p=>p.id!==project.id)]);
  }
  if (first) promote(projects.get(first));
  else {
    promote(lead);
    for (const project of order.slice(1)) {
      if (tried.size >= budget) break;
      promote(project);
    }
  }
  function visit(prefix,rest) {
    if (!rest.length) return consider(prefix);
    for (const p of rest) {
      if (tried.size >= budget) break;
      if (!prefix.length && first && p.id!==first) continue;
      visit([...prefix,p],rest.filter(item=>item.id!==p.id));
    }
  }
  if (order.length<=5) visit([],order);
  return [base,other].filter(Boolean).map(result=>({...result,attempts:tried.size}));
}

export function previewWeekPlan(deck, now = new Date(), includeRoutines = true) {
  const {week,next} = weekBounds(now);
  const start = +date(week), end = +date(next);
  const snapshot = {week,savedDay:dayKey(now),start,end,items:plannedInWindow(deck,start,end)};
  // A week saves only IDs and deadlines, never task or project names.
  const planned = new Set(snapshot.items.map(item=>item.id)), projects = [];
  for (const [id,tasks] of weeklyProjectGroups(deck)) {
    if (tasks.some(t=>!t.completedAt || planned.has(t.id) ||
        (Date.parse(t.completedAt) >= start && Date.parse(t.completedAt) < end))) {
      projects.push({id,deadlineAt:tasks[0].project.deadlineAt,members:tasks.map(t=>t.id).sort()});
    }
  }
  if (projects.length) snapshot.projects = projects.sort((a,b)=>a.id < b.id ? -1 : 1);
  if (includeRoutines) {
    // Persist absolute local-day boundaries, so travel cannot move a forecast.
    snapshot.routines = repeatReservations(deck.tasks,{start,end},now)
      .filter(hold => !hold.tentative && hold.from >= start)
      .map(({id,from,to}) => {
        const day = new Date(from);
        day.setHours(0,0,0,0);
        const tomorrow = plusDays(day,1);
        tomorrow.setHours(0,0,0,0);
        return {id,start:+day,end:+tomorrow,minutes:(to-from)/60000};
      }).sort((a,b) => a.start-b.start || a.id.localeCompare(b.id));
  }
  return snapshot;
}

// Forecasts belong to a series and an original day, never a task title. Follow
// generated successors only, consume a day at most once and skip saved IDs.
function matchedRoutines(deck, saved, original) {
  const matched = new Map();
  if (!saved.routines?.length) return matched;
  const all = new Map(deck.tasks.map(task => [task.id,task]));
  const groups = new Map(), visited = new Set();
  for (const row of saved.routines) {
    if (!groups.has(row.id)) groups.set(row.id,[]);
    groups.get(row.id).push(row);
  }
  for (const [root, slots] of groups) {
    let id = root;
    while (slots.length && all.has(id) && !visited.has(id)) {
      visited.add(id);
      const task = all.get(id);
      const when = Date.parse(task.recurrenceOriginAt ?? task.dueAt);
      const index = slots.findIndex(row => row.start <= when && when < row.end);
      if (index >= 0 && !original.has(id)) matched.set(id,slots.splice(index,1)[0].minutes);
      id = task.generatedNextTaskID;
      if (groups.has(id)) break;
    }
  }
  return matched;
}

export function confirmWeekPlan(workspace, expected, now = new Date()) {
  const snapshot = previewWeekPlan(workspace.deck,now,expected?.routines !== undefined);
  const history = readCommitments(workspace.commitments) ?? [];
  if (JSON.stringify(snapshot) !== JSON.stringify(expected) || history.some(row=>row.week === snapshot.week)) return false;
  const oldest = dayKey(plusDays(snapshot.week,-21));
  workspace.commitments = [snapshot,...history.filter(row=>row.week >= oldest && row.week < snapshot.week)].slice(0,4);
  return true;
}

function weeklyProjectGroups(deck) {
  const groups = new Map();
  for (const task of deck.tasks) {
    if (task.deletedAt || !task.project) continue;
    if (!groups.has(task.project.id)) groups.set(task.project.id,[]);
    groups.get(task.project.id).push(task);
  }
  return groups;
}

// Weekly minutes are historical. The outlook uses today's live bookings and
// counts only their remaining duration, after deducting saved focus once.
function projectWeeks(deck,saved,current,seconds,start,end,now) {
  const groups = weeklyProjectGroups(deck);
  const baselines = new Map((saved?.projects ?? []).map(p=>[p.id,p]));
  if (!groups.size && !baselines.size) return [];
  const assigned = new Set((saved?.projects ?? []).flatMap(p=>p.members));
  const original = new Map((saved?.items ?? []).map(t=>[t.id,t.minutes]));
  const latest = new Map(current.map(t=>[t.id,t.minutes]));
  const logged = new Map();
  for (const record of deck.focusSessions) {
    logged.set(record.taskID,(logged.get(record.taskID) ?? 0)+record.durationSeconds);
  }

  const overlaps = new Set(), spans = [];
  for (const task of deck.tasks) {
    if (task.deletedAt || task.completedAt) continue;
    for (const part of scheduleParts(task)) {
      const from = Date.parse(part.startAt), to = from+part.minutes*60000;
      if (to > now) spans.push({id:task.id,from,to});
    }
  }
  let previous;
  for (const span of spans.sort((a,b)=>a.from-b.from)) {
    if (previous && previous.to > span.from) {
      overlaps.add(previous.id);
      overlaps.add(span.id);
    }
    if (!previous || span.to > previous.to) previous = span;
  }

  const rows = [];
  for (const id of new Set([...groups.keys(),...baselines.keys()])) {
    const group = groups.get(id) ?? [], plan = baselines.get(id), project = group[0]?.project;
    const committed = plan ? plan.members.reduce((n,t)=>n+(original.get(t) ?? 0),0) : null;
    const booked = group.reduce((n,t)=>n+(latest.get(t.id) ?? 0),0);
    // Attribute focus to the saved project exactly once, even after a move.
    const members = [...(plan?.members ?? []),...group.map(t=>t.id).filter(t=>!assigned.has(t))];
    const actual = members.reduce((n,t)=>seconds.has(t) ? (n ?? 0)+seconds.get(t) : n,null);
    const active = group.filter(t=>!t.completedAt);
    const lastDone = Math.max(-Infinity,...group.filter(t=>t.completedAt).map(t=>Date.parse(t.completedAt)));
    if (!plan && !booked && actual === null && !(active.length && start <= now && now < end) &&
        !(start <= lastDone && lastDone < end)) continue;

    let uncovered = 0, needsEstimate = false, reviewBookings = false, finish = -Infinity;
    const steps = new Map(group.map(t=>[t.id,t]));
    for (const task of active) {
      const left = task.estimatedMinutes-Math.floor((logged.get(task.id) ?? 0)/60);
      if (left <= 0) needsEstimate = true;
      const future = scheduleParts(task).map(spanOf).filter(p=>p.to > now);
      const reserved = future.reduce((n,p)=>n+p.to-Math.max(now,p.from),0);
      uncovered += Math.max(0,left-Math.floor(reserved/60000));
      if (overlaps.has(task.id)) reviewBookings = true;
      if (!future.length) continue;
      if (Date.parse(task.availableAt) > future[0].from) reviewBookings = true;
      for (const prerequisite of task.project.requires) {
        const other = steps.get(prerequisite);
        if (!other || (!other.completedAt && (scheduleParts(other).map(spanOf).at(-1)?.to ?? Infinity) > future[0].from))
          reviewBookings = true;
      }
      finish = Math.max(finish,future.at(-1).to);
    }
    if (uncovered || needsEstimate || reviewBookings) finish = -Infinity;
    if (!active.length) finish = lastDone;
    // Signed seconds from each target. Missing targets and unknown finishes stay unknown.
    const difference = target => {
      if (!target || !Number.isFinite(finish)) return null;
      const delta = finish - Date.parse(target);
      return Math.sign(delta) * Math.ceil(Math.abs(delta) / 1000);
    };
    const promiseSeconds = difference(plan?.deadlineAt), deadlineSeconds = difference(project?.deadlineAt);
    const late = promiseSeconds > 0, currentLate = deadlineSeconds > 0;
    const attention = currentLate || late || actual === null || needsEstimate || reviewBookings || !!(active.length && (!booked || uncovered));
    rows.push({id,name:project?.name ?? null,promised:plan?.deadlineAt ?? null,deadline:project?.deadlineAt ?? null,
      committed,latest:booked,actual,unbooked:project ? uncovered : null,finish:Number.isFinite(finish) ? iso(new Date(finish)) : null,
      completed:!!project && !active.length,needsEstimate,reviewBookings,promiseSeconds,deadlineSeconds,late,currentLate,attention});
  }
  const activeDelay = row => !row.completed && row.currentLate ? row.deadlineSeconds : 0;
  return rows.sort((a,b)=>activeDelay(b)-activeDelay(a) || Number(b.attention)-Number(a.attention) || (a.id < b.id ? -1 : 1));
}

export function compareWeekPlan(workspace, week, now = new Date()) {
  const {deck} = workspace;
  const history = readCommitments(workspace.commitments) ?? [];
  const saved = history.find(row=>row.week === week);
  const start = saved?.start ?? +date(week), end = saved?.end ?? +plusDays(week,7);
  const current = plannedInWindow(deck,start,end);
  const sum = rows => rows.reduce((total,row)=>total+row.minutes,0);
  const secondsByID = new Map();
  let actual = null;
  for (const record of deck.focusSessions) {
    const from = Date.parse(record.startedAt), to = Date.parse(record.endedAt);
    const seconds = weeklySeconds(record,start,end);
    if (seconds || (record.durationSeconds === 0 && from < end && (from === to ? from >= start : to > start))) {
      actual = (actual ?? 0) + seconds;
      secondsByID.set(record.taskID,(secondsByID.get(record.taskID) ?? 0)+seconds);
    }
  }
  const result = {saved,latest:sum(current),actual,changes:[],added:0};
  result.projects = projectWeeks(deck,saved,current,secondsByID,start,end,+now);
  if (!saved) return result;
  const tasks = new Map(deck.tasks.filter(t=>!t.deletedAt).map(t=>[t.id,t]));
  const original = new Set(saved.items.map(row=>row.id));
  // A task's current schedule and completion status cannot change its saved group.
  const committed = saved.items.map(({id,minutes})=>({
    id,task:tasks.get(id),committedMinutes:minutes,seconds:secondsByID.get(id) ?? null
  }));
  const matched = matchedRoutines(deck,saved,original);
  const routines = [...matched.keys()].sort().map(id=>({
    id,task:tasks.get(id),committedMinutes:matched.get(id),seconds:secondsByID.get(id) ?? null,routine:true
  }));
  const incidental = [...secondsByID.keys()].filter(id=>!original.has(id) && !matched.has(id)).sort().map(id=>({
    id,task:tasks.get(id),committedMinutes:null,seconds:secondsByID.get(id)
  }));
  const total = rows => rows.reduce((sum,row)=>sum+(row.seconds ?? 0),0);
  result.breakdown = {committedSeconds:total(committed),incidentalSeconds:total(incidental),
    rows:[...committed,...routines,...incidental]};
  if (saved.routines?.length) result.breakdown.routineSeconds = total(routines);
  const latest = new Map(current.map(row=>[row.id,row.minutes]));
  const counts = new Map();
  for (const row of history) {
    if (row.week > week) continue;
    for (const {id} of row.items) counts.set(id,(counts.get(id) ?? 0)+1);
  }
  result.routineMinutes = sum(saved.routines ?? []);
  result.committed = sum(saved.items) + result.routineMinutes;
  result.added = current.filter(row=>!original.has(row.id) && !matched.has(row.id)).length;
  for (const {id,minutes} of saved.items) {
    const task = tasks.get(id), revised = latest.get(id) ?? 0, weeks = counts.get(id);
    if (minutes === revised && !(weeks > 1 && task && !task.completedAt)) continue;
    result.changes.push({id,task,original:minutes,current:revised,weeks});
  }
  result.changes.sort((a,b)=>a.current-b.current || a.id.localeCompare(b.id));
  return result;
}

// Working windows follow local calendar days. Closed days and lunch never
// contribute to capacity. A preview-only override can replace the weekly rules.
export function deliveryWindows(now,startMinute,endMinute,rules=null) {
  const {workHours,weekdaysOnly,lunch,lunchStart,lunchEnd} = {...scheduleDefaults,...rules};
  const hours = parseWorkHours(workHours);
  if (!Number.isInteger(startMinute) || !Number.isInteger(endMinute) || startMinute < 0 ||
      endMinute > 1440 || startMinute >= endMinute) return [];
  if (lunch && !(Number.isInteger(lunchStart) && Number.isInteger(lunchEnd) &&
      lunchStart % 15 === 0 && lunchEnd % 15 === 0 && lunchStart >= 0 && lunchStart < lunchEnd && lunchEnd <= 1440)) return [];
  const windows = [], instant = +date(now);
  let cursor = date(now);
  for (let i=0; i<14; i++,cursor=plusDays(cursor,1)) {
    const day = dayKey(cursor), bounds = plannerBounds(day);
    if (!bounds) continue;
    const ranges = customDay(hours,bounds.start);
    if (!ranges && weekdaysOnly && [6,0].includes(new Date(bounds.start).getDay())) continue;
    const point = n => n === 0 ? bounds.start : n === 1440 ? bounds.end : Date.parse(plannerSlot(day,n));
    const pause = lunch ? [point(lunchStart),point(lunchEnd)] : null;
    if (pause && !(pause[1] > pause[0])) continue;
    const add = (from,to) => { if (to > from) windows.push({from,to}); };
    for (const range of ranges ?? [{from:startMinute,to:endMinute}]) {
      const from = Math.max(instant,point(range.from)), to = point(range.to);
      if (pause) {
        add(from,Math.min(to,pause[0]));
        add(Math.max(from,pause[1]),to);
      } else add(from,to);
    }
  }
  return windows;
}

// The timer hold is separate from calendar events so it never gains a buffer.
export function deliveryForecast(deck, id, now, startMinute, endMinute, busy = [], rules = null, focusUntil, baseOnly = false) {
  const failure = reason => ({parts:{}, finish:null, latestStart:null, shortage:0, moved:null, reason});
  const members = deck.tasks.filter(task => !task.deletedAt && task.project?.id === id);
  const pending = members.filter(task => !task.completedAt);
  const project = pending[0]?.project;
  if (!project || members.some(task => task.project.deadlineAt !== project.deadlineAt) ||
      pending.some(task => task.recurrence !== 'none')) return [failure('blocked')];
  // Advance from the previous civil date, so a skipped day cannot book the next one twice.
  const days = [date(now)];
  for (let i=1; i<=14; i++) days.push(plusDays(days[i-1],1));
  const instant = +date(now), horizon = plannerBounds(dayKey(days[14]))?.start;
  const deadline = Date.parse(project.deadlineAt);
  if (!Number.isInteger(startMinute) || !Number.isInteger(endMinute) || startMinute < 0 ||
      endMinute > 1440 || endMinute <= startMinute || pending.length > 128 ||
      !Number.isFinite(horizon) || !Number.isFinite(deadline) || deadline > horizon) return [failure('bounds')];
  if (pending.some(task => task.id === deck.activeFocus?.taskID)) return [failure('active')];
  const stamp = t => iso(new Date(t));
  const minimum = rules == null ? 1 : rules.split === false ? Infinity : rules.minimum ?? 15;
  if (minimum !== Infinity && minimum !== 1 && (!Number.isInteger(minimum) || minimum < 15 ||
      minimum > 1440 || minimum % 15 !== 0)) return [failure('bounds')];
  const windows = deliveryWindows(now,startMinute,endMinute,rules);
  const byID = (a,b) => a.id < b.id ? -1 : a.id > b.id ? 1 : 0;
  const seconds = lifetimeFocusByTask(deck.focusSessions);
  const ready = new Set(members.filter(t => t.completedAt).map(t => t.id));
  const ids = new Set(pending.map(t => t.id)), ordered = [];
  // A missed standalone start can move. Replan a started project in place.
  const affected = deliveryRepairTargets(pending,instant,seconds);
  const repairing = affected.size > 0;
  const history = new Map(), ongoing = [];
  const unsorted = pending.slice().sort(byID);
  while (unsorted.length) {
    const index = unsorted.findIndex(t => t.project.requires.every(prior => ready.has(prior)));
    if (index < 0) return [failure('blocked')];
    const [task] = unsorted.splice(index,1);
    const recorded = seconds.get(task.id) ?? 0;
    if (task.estimatedMinutes <= Math.floor(recorded/60)) return [failure('estimate')];
    const bookings = scheduleParts(task);
    const requires = task.project.requires.filter(prior => ids.has(prior));
    const prefix = repairing ? bookings.filter(p => spanOf(p).from < instant).map(p => ({...p})) : [];
    const future = bookings.slice(prefix.length);
    const current = prefix.length && spanOf(prefix.at(-1)).to > instant ? prefix.at(-1) : null;
    // Elapsed reservations are not proof of work. Only the remaining
    // whole minutes in a live block can cover unrecorded effort.
    const liveMinutes = current ? Math.floor((spanOf(current).to-instant)/minuteMS) : 0;
    if (current) ongoing.push(spanOf(current));
    const elapsed = prefix.reduce((sum,p) => sum+p.minutes,0) - liveMinutes;
    if (elapsed > Math.floor(recorded/60) || (prefix.length && requires.length)) return [failure('review')];
    const keep = task.scheduleLocked || (repairing && !affected.has(task.id) && future.length);
    const minutes = task.estimatedMinutes - Math.floor(recorded/60) - liveMinutes;
    if (task.scheduleLocked && !future.length && minutes > 0) return [failure('locked')];
    const limit = task.deadlineDay ? Math.min(horizon, plannerBounds(task.deadlineDay)?.end) : horizon;
    if (!Number.isFinite(limit)) return [failure('bounds')];
    if (current && minutes <= 0) {
      if (task.scheduleLocked && future.length) return [failure('locked')];
      prefix.pop();
      ordered.push({id:task.id,requires:[],minutes:current.minutes,earliest:spanOf(current).from,fixed:[current],limit});
    } else {
      ordered.push({id:task.id,requires,minutes,
        earliest:Math.max(current ? spanOf(current).to : instant,task.availableAt ? Date.parse(task.availableAt) : instant),
        fixed:keep ? future : [],limit});
    }
    if (prefix.length) history.set(task.id,prefix);
    ready.add(task.id);
  }

  // Earlier deadlines propagate to predecessors, including the first fixed
  // booking of a locked successor. Ties retain topological order.
  const limits = new Map(), pinned = {}, flexible = [], locks = [];
  for (const step of ordered.slice().reverse()) {
    const limit = Math.min(step.limit, limits.get(step.id) ?? horizon);
    const first = step.fixed.length ? Date.parse(step.fixed[0].startAt) : null;
    if (first !== null) {
      if (first < step.earliest || spanOf(step.fixed.at(-1)).to > limit ||
          step.fixed.reduce((n,p) => n+p.minutes,0) < step.minutes) return [failure('locked')];
      pinned[step.id] = step.fixed.map(part => ({...part}));
      locks.push(...step.fixed.map(spanOf).filter(h => h.from >= instant));
    } else flexible.push({...step,limit});
    for (const prior of step.requires) limits.set(prior, Math.min(limits.get(prior) ?? horizon,first ?? limit));
  }
  flexible.reverse().sort((a,b) => a.limit-b.limit);
  const outside = deck.tasks.filter(t => !t.completedAt && !t.deletedAt && t.project?.id !== id);
  const holds = paddedBusy({busy},parseWorkHours(rules?.workHours)).concat(ongoing);
  if (deck.activeFocus?.runningSince && focusUntil > instant) holds.push({from:instant,to:+focusUntil});
  for (const h of repeatReservations(outside,{start:instant,end:horizon},new Date(instant))) {
    if (!h.tentative) holds.push({from:h.from,to:h.to});
  }
  for (const task of outside) {
    for (const part of scheduleParts(task)) {
      const span = spanOf(part);
      if (span.to > instant && span.from < horizon) holds.push({...span,owner:task.id});
    }
  }

  function gaps(open, excluded) {
    const ranges = excluded.slice().sort((a,b) => a.from-b.from), output = [];
    let index = 0;
    for (const window of open) {
      let cursor = window.from;
      while (index < ranges.length && ranges[index].to <= cursor) index++;
      for (let i = index; i < ranges.length && ranges[i].from < window.to; i++) {
        const hold = ranges[i];
        if (hold.from > cursor) output.push({from:cursor,to:hold.from});
        cursor = Math.max(cursor, hold.to);
        if (cursor >= window.to) break;
      }
      if (cursor < window.to) output.push({from:cursor,to:window.to});
    }
    return output;
  }
  function allocate(total, after, before, free, split) {
    const floor = split ? Math.min(total,minimum) : total;
    const count = Math.floor(total/floor), selected = [];
    let capacity = 0;
    // Keep up to count largest slots, preferring earlier ties. Distribute the
    // work as soon as their total fits without leaving a sub-minimum tail.
    for (const gap of free) {
      const start = Math.ceil(Math.max(after,gap.from)/minuteMS)*minuteMS;
      const minutes = Math.min(total,Math.floor((Math.min(before,gap.to)-start)/minuteMS));
      if (minutes < floor) continue;
      if (selected.length === count) {
        let shortest = count-1;
        for (let i=count-2; i>=0; i--) if (selected[i].minutes < selected[shortest].minutes) shortest=i;
        if (minutes <= selected[shortest].minutes) continue;
        capacity -= selected.splice(shortest,1)[0].minutes;
      }
      selected.push({startAt:stamp(start),minutes});
      capacity += minutes;
      if (capacity >= total) {
        let remaining = total;
        for (const [index,part] of selected.entries()) {
          part.minutes = Math.min(part.minutes,remaining - (selected.length-index-1)*floor);
          remaining -= part.minutes;
        }
        return selected;
      }
    }
    return [];
  }
  function place(free, after) {
    const parts = {...pinned};
    for (const step of flexible) {
      let start = Math.max(after,step.earliest);
      for (const prior of step.requires) {
        if (!parts[prior]) return null;
        start = Math.max(start,spanOf(parts[prior].at(-1)).to);
      }
      const chosen = allocate(step.minutes,start,step.limit,free,true);
      if (!chosen.length) return null;
      parts[step.id] = chosen;
      free = gaps(free,chosen.map(spanOf));
    }
    const finish = Math.max(...Object.values(parts).map(list => spanOf(list.at(-1)).to));
    return {parts,free,finish};
  }
  function evaluate(moving, computeLatest) {
    let free = gaps(windows, moving ? holds.filter(h => h.owner !== moving.id) : holds);
    for (const lock of locks) {
      if (!free.some(g => g.from <= lock.from && lock.to <= g.to)) return failure('locked');
      free = gaps(free,[lock]);
    }
    const trial = place(free,instant);
    if (!trial) return failure('capacity');
    if (moving) {
      const day = dayKey(moving.dueAt);
      if (moving.deadlineDay && moving.deadlineDay < day) return failure('capacity');
      const after = Math.max(Date.parse(moving.dueAt)+1000,moving.availableAt ? Date.parse(moving.availableAt) : instant);
      const replacement = allocate(moving.estimatedMinutes,after,plannerBounds(day).end,trial.free,false);
      if (!replacement.length) return failure('capacity');
      trial.parts[moving.id] = replacement;
      free = gaps(free,replacement.map(spanOf));
    }
    let shortage = 0, latestStart = null;
    for (const step of ordered) {
      let covered = 0;
      for (const part of trial.parts[step.id]) {
        const {from,to} = spanOf(part);
        covered += Math.max(0,Math.floor((Math.min(to,deadline)-from)/minuteMS));
      }
      shortage += Math.max(0,step.minutes-covered);
    }
    if (computeLatest && (flexible.length || locks.length) && trial.finish <= deadline) {
      let low = Math.floor(instant/minuteMS);
      let high = Math.floor(locks.reduce((end,h) => Math.min(end,h.from),deadline)/minuteMS);
      while (low < high) {
        const mid = low + Math.ceil((high-low)/2);
        if (place(free,mid*minuteMS)?.finish <= deadline) low = mid;
        else high = mid-1;
      }
      latestStart = stamp(low*minuteMS);
    }
    // Only restore history after evaluating the remaining capacity.
    for (const [key,prefix] of history) {
      const {from,to} = spanOf(prefix.at(-1));
      if (to > instant) shortage += Math.max(0,Math.ceil((to-Math.max(deadline,from))/minuteMS));
      trial.parts[key] = prefix.concat(trial.parts[key]);
    }
    return {parts:trial.parts,finish:stamp(trial.finish),latestStart,shortage,moved:moving?.id ?? null,reason:null};
  }

  const base = evaluate(null,!baseOnly);
  if (baseOnly || repairing) return [base];
  if (base.finish && Date.parse(base.finish) <= deadline) return [base];
  const candidates = outside.filter(t => t.dueAt && Date.parse(t.dueAt) >= instant &&
    Date.parse(t.dueAt) < deadline && !t.project && t.id !== deck.activeFocus?.taskID &&
    t.recurrence === 'none' && !t.scheduleLocked && !t.plannedBlocks.length && !t.reminderAt)
    .sort((a,b) => Date.parse(a.dueAt)-Date.parse(b.dueAt) || byID(a,b));
  let best = base.finish ? Date.parse(base.finish) : Infinity, winner = null;
  for (const candidate of candidates.slice(0,32)) {
    const end = Date.parse(evaluate(candidate,false).finish);
    if (end < best) { best = end; winner = candidate; }
  }
  return winner ? [base,evaluate(winner,true)] : [base];
}

// Project relationships are explicit. Missing predecessors never become "done".
export function projectBlocked(task,tasks) {
  return task.project?.requires.some(id => !tasks.some(other => other.id === id &&
    other.project?.id === task.project.id && !other.deletedAt && other.completedAt)) ?? false;
}

function readProject(input) {
  const id = uuid(input.id), name = input.name;
  const deadlineAt = readReminder(input.deadlineAt);
  check(typeof name === 'string' && name.length <= 120 && /[^\s\u0085\u200B]/u.test(name) && deadlineAt &&
    Array.isArray(input.requires) && input.requires.length < 128, 'Invalid project.');
  const requires = input.requires.map(uuid);
  check(new Set(requires).size === requires.length, 'Invalid project.');
  return {id,name,deadlineAt,requires};
}

function validateProjects(tasks) {
  const groups = new Map();
  for (const task of tasks) {
    if (!task.project) continue;
    const p = task.project;
    const members = groups.get(p.id) ?? new Map();
    const first = members.values().next().value;
    check(task.recurrence === 'none' && members.size < 128 && (!first ||
      first.name === p.name && first.deadlineAt === p.deadlineAt), 'Invalid project.');
    members.set(task.id,p);
    groups.set(p.id,members);
  }
  for (const members of groups.values()) {
    const visiting = new Set(), done = new Set();
    function visit(id) {
      if (!members.has(id) || done.has(id)) return;
      check(!visiting.has(id),'Circular dependency.');
      visiting.add(id);
      members.get(id).requires.forEach(visit);
      visiting.delete(id);
      done.add(id);
    }
    for (const id of members.keys()) visit(id);
  }
}

export function projectChain(ids) {
  return new Map(ids.map((id,index) => [id,new Set(index ? [ids[index-1]] : [])]));
}

export function copyProject(deck,{source,name,deadlineAt,omitMissing=false},expectedTasks,now=new Date()) {
  check(JSON.stringify(deck.tasks) === JSON.stringify(expectedTasks),'Review the latest project.');
  const members = deck.tasks.filter(t=>!t.deletedAt && t.project?.id === source);
  check(members.length > 0 && members.length <= 128,'Invalid project.');
  const due = new Date(Math.floor(+date(deadlineAt)/1000)*1000);
  const project = readProject({id:newID(),name:text(name),deadlineAt:due,requires:[]});
  const ids = new Map(members.map(t=>[t.id,newID()]));
  // Move civil dates, not instants. A daylight saving transition must not move a deadline by an extra day.
  const shift = calendarStamp(project.deadlineAt) - calendarStamp(members[0].project.deadlineAt);
  const copies = members.map(task=>{
    const requires = task.project.requires.filter(key=>ids.has(key)).map(key=>ids.get(key));
    check(omitMissing || requires.length === task.project.requires.length,'Confirm omitted prerequisites.');
    let deadlineDay = null;
    if (task.deadlineDay) {
      const day = new Date(Date.parse(task.deadlineDay) + shift);
      check(day.getUTCFullYear() >= 1583 && day.getUTCFullYear() <= 9999,'Choose a valid deadline between 1583 and 9999.');
      deadlineDay = day.toISOString().slice(0,10);
    }
    return readTask({id:ids.get(task.id),title:task.title,direction:task.direction,notes:task.notes,
      estimatedMinutes:task.estimatedMinutes,priority:task.priority,deadlineDay,
      subtasks:task.subtasks.map(step=>step.title),project:{...project,requires}},now);
  });
  const proposed = unique([...deck.tasks,...copies]);
  validateProjects(proposed);
  deck.tasks = proposed;
  return project.id;
}

export function saveProject(deck, {id,name,deadlineAt,members}, expectedTasks) {
  check(JSON.stringify(deck.tasks) === JSON.stringify(expectedTasks),'Review the latest project.');
  id = id ? uuid(id) : newID();
  const keys = new Set(Object.keys(members));
  const due = new Date(Math.floor(+new Date(deadlineAt)/1000)*1000);
  const proposed = deck.tasks.map(task => {
    if (keys.has(task.id)) {
      const requires = members[task.id];
      check(!task.deletedAt && (!task.project || task.project.id === id) &&
        Array.isArray(requires) && requires.every(step => keys.has(step)), 'Invalid project.');
      return {...task,project:readProject({id,name:name.trim(),deadlineAt:due,requires})};
    }
    if (task.project?.id !== id) return task;
    if (task.deletedAt && keys.size) {
      return {...task,project:readProject({...task.project,name:name.trim(),deadlineAt:due})};
    }
    const copy = {...task};
    delete copy.project;
    return copy;
  });
  check(proposed.filter(t=>!t.deletedAt && t.project?.id === id).length === keys.size, 'Invalid project.');
  validateProjects(proposed);
  deck.tasks = proposed;
  return id;
}

function deliverySnapshot(deck,busy,focusUntil) {
  return JSON.stringify([deck.tasks,deck.activeFocus,busy,focusUntil,Intl.DateTimeFormat().resolvedOptions().timeZone]);
}

export function previewDelivery(deck,id,startMinute,endMinute,busy=[],focusUntil,now=new Date(),rules=null) {
  return {id,startMinute,endMinute,asOf:+now,rules:structuredClone(rules),snapshot:deliverySnapshot(deck,busy,focusUntil),
    history:JSON.stringify(deck.focusSessions),options:deliveryForecast(deck,id,now,startMinute,endMinute,busy,rules,focusUntil)};
}

export function applyDelivery(deck,preview,index,busy=[],focusUntil,now=new Date()) {
  const {id,startMinute,endMinute} = preview;
  const fresh = previewDelivery(deck,id,startMinute,endMinute,busy,focusUntil,now,preview.rules);
  const option = fresh.options[index];
  check(fresh.snapshot === preview.snapshot && fresh.history === preview.history && option &&
    option.finish && !option.reason && JSON.stringify(option) === JSON.stringify(preview.options[index]),
    'Review the latest project.');
  const before = {};
  const proposed = deck.tasks.map(task => {
    const parts = option.parts[task.id];
    if (!parts?.length || task.scheduleLocked || JSON.stringify(scheduleParts(task)) === JSON.stringify(parts)) return task;
    check(!task.completedAt && !task.deletedAt && task.recurrence === 'none' &&
      task.id !== deck.activeFocus?.taskID,'Review the latest project.');
    before[task.id] = {dueAt:task.dueAt, plannedBlocks:task.plannedBlocks};
    return readTask({...task,dueAt:parts[0].startAt,plannedBlocks:parts.length === 1 && parts[0].minutes === task.estimatedMinutes ? [] : parts},now);
  });
  check(Object.keys(before).length > 0,'No schedule changes.');
  deck.tasks = proposed;
  return {before,appliedAt:+now,snapshot:deliverySnapshot(deck,busy,focusUntil)};
}

export function undoDelivery(deck,undo,busy=[],focusUntil,now=new Date()) {
  check(undo.snapshot === deliverySnapshot(deck,busy,focusUntil),'Review the latest project.');
  const started = t => JSON.stringify(scheduleParts(t).filter(p => {
    const {from} = spanOf(p);
    return from >= undo.appliedAt && from < +now;
  }));
  deck.tasks = deck.tasks.map(task => {
    if (!undo.before[task.id]) return task;
    const restored = {...task,...undo.before[task.id]};
    check(started(task) === started(restored),'Review the latest project.');
    return restored;
  });
}
