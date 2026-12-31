import {newDeck, isWaiting, deadlineBeforeAvailability, repeatReservations, repeatMask, repeatPreview, occurrenceMove, keepSample, serializeDeck, dayKey, tasksFor, saveTask, toggleTask, skipOccurrence, trashTask, restoreTask,
  previewFileMerge, resolveFileMerge, reviewMergeProjects, mergeHistoryWarnings, pauseForHandoff, readSharedFile, verifySharedFile, updateSharedFile,
  decodeWorkspace, snapshotTiming, withoutSamples, serializeRecovery, previewWorkspaceImport, previewWorkspaceRestore, replaceWorkspace, discardRecovery,
  workspaceUpdate, withStorageLock, saveWorkspace, dailyPreferences, dailyReview, setDailyPriorities, toggleDailyCarry, previewBatchEdit, applyBatchEdit,
  focusStart, focusPause, focusStop, elapsed, focusedSeconds, budget, estimateReview,
  startBlockFocus, interruptedSeconds, rememberBlock, reviewBlockExtension, runningGoalEnd,
  startSlotFocus, matchingSlotGoal, transferableBlock, focusTimerTarget, createFocusDock, focusDockKey,
  weeklyPreferences, toggleWeeklyGoal, weeklyReview, previewWeekPlan, confirmWeekPlan, compareWeekPlan, removeSampleHistory,
  focusRecords, focusRecordLocked, previewFocusRecord, addFocusRecord, editFocusRecord,
  deleteFocusRecord, undoFocusRecord,
  effectiveReminderAt, reminderQueue, inputInstant, readyForFocus, nextProjectStep,
  visibleStart, displayMinutes, deadlineReference, lastOccupiedDay,
  calendarBusy, calendarFileLimit, exportCalendar, parseCalendar,
  defaultWorkHours, parseWorkHours, workWindows,
  plannerDays, plannerBounds, plannerSlot, plannerInstant, plannerSuggestion, plannerFits, planBlocks, plannerConflicts, repeatMoveReview, movePlan, previewBudgetMoves, smartPreview, affectedBookings, scheduleContext, scheduleDefaults, scheduleParts, scheduleMoves, applySmartPlan, undoSmartPlan,
  previewCapture, applyCapture, undoCapture, searchTasks,
  compareProjectLoad,
  projectBlocked, saveProject, previewDelivery, applyDelivery, undoDelivery, copyProject, projectChain,
  parseQuickEntry, correctQuickTime, unresolvedQuickTime, quickTemplates, slotSuggestions, reviseRemaining, priorityFilters, dateFilters, parseSavedViews, matchesTaskFilters} from './model.mjs';
import {readLanguage, selectLanguage, tr, t, bindShell} from './i18n.mjs';

readLanguage();
const ui = t;
const translateShell = bindShell(document.querySelector('.shell'));
translateShell();

const $ = selector => document.querySelector(selector);
const modal = $('#modal');
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'}[c]));
const pad = n => String(n).padStart(2, '0');
const fmt = (value, options) => new Date(value).toLocaleDateString(tr('en-US', 'zh-CN'), options);
const time = value => new Date(value).toLocaleTimeString(tr('en-US', 'zh-CN'), {hour:'numeric',minute:'2-digit'});
const minutes = n => n >= 60
  ? Math.floor(n / 60) + tr('h', '时') + (n % 60 ? ' ' + n % 60 + tr('m', '分') : '')
  : n + tr('m', '分');
const duration = sec => sec && sec < 60 ? sec + tr('s', '秒') : minutes(Math.floor(sec / 60));
const exact = sec => sec >= 60 && sec % 60 ? `${duration(sec)} ${sec % 60}${tr('s', '秒')}` : duration(sec);
function dateAt(offset, hours = 9, min = 0) {
  const date = new Date();
  date.setDate(date.getDate() + offset);
  date.setHours(hours, min, 0, 0);
  return date;
}

const paths = {
  projects:'M3 5h6v6H3zM15 13h6v6h-6zM6 11v5h9M9 8h9v5',
  pin:'M8 3h8M9 3v6l-4 4v2h14v-2l-4-4V3M12 15v6',
  plus:'M12 4v16M4 12h16', close:'M5 5l14 14M5 19 19 5', menu:'M3 5h18M3 12h18M3 19h18',
  search:'M17 10a7 7 0 1 1-14 0 7 7 0 1 1 14 0ZM15 15l6 6',
  settings:'M10 2h4l.8 2.6 2 .9 2.5-1.1 2.1 3.5-2 2.2v3.7l2 2.2-2.1 3.5-2.5-1.1-2 .9L14 22h-4l-.8-2.7-2-.9-2.5 1.1L2.6 16l2-2.2v-3.7l-2-2.2 2.1-3.5 2.5 1.1 2-.9ZM15.5 12a3.5 3.5 0 1 1-7 0 3.5 3.5 0 1 1 7 0Z',
  today:'M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.5 1.5m11 11L19 19M5 19l1.5-1.5m11-11L19 5M17 12a5 5 0 1 1-10 0 5 5 0 1 1 10 0Z',
  inbox:'M3 13l3-9h12l3 9v7H3zM3 13h5l1 3h6l1-3h5',
  overdue:'M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0ZM12 7v6m0 3v.3',
  tomorrow:'M3 18h18M6 21h12M6 15a6 6 0 1 1 12 0M2 14h1m18 0h1M4 6l1.5 1.5M20 6l-1.5 1.5M12 2v4',
  week:'M5 5h14q2 0 2 2v12q0 2-2 2H5q-2 0-2-2V7q0-2 2-2ZM3 10h18M7 3v4m10-4v4M7 14h3m4 0h3m-10 3h3',
  all:'M8 5h13M8 12h13M8 19h13M3 5h.5M3 12h.5M3 19h.5',
  completed:'M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0ZM8 12l3 3 5-6',
  trash:'M3 6h18M9 6V3h6v3M5 6l1 15h12l1-15M10 10v7m4-7v7',
  data:'M3 14v6h18v-6M12 3v12m-5-5 5 5 5-5', bars:'M4 20v-6m7 6V4m7 16V9',
  play:'M6 4.5q0-2 2-1L20 11q1.5 1 0 2L8 20.5q-2 1-2-1Z', pause:'M8 5v14m8-14v14', stop:'M5 5h14v14H5Z',
  edit:'M4 16 17 3l4 4L8 20l-5 1ZM14 6l4 4', check:'M5 12l5 5L20 7', enter:'M20 5v10H4m6-6-6 6 6 6',
  repeat:'M3 11V8q0-2 2-2h15l-3-3m0 6 3-3M21 13v3q0 2-2 2H4l3 3m0-6-3 3',
  clock:'M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0ZM12 7v5l3 2',
  arrow:'M4 12h16m-6-6 6 6-6 6', down:'M6 9l6 6 6-6', sort:'M7 20V4L3 8m14-4v16l4-4',
  filter:'M3 7h5m4 0h9M3 17h10m4 0h4M8 4v6h4V4ZM13 14v6h4v-6Z',
  hash:'M5 8h16M3 16h16M10 3 6 21M18 3l-4 18',
  steps:'M9 6h12M9 17h12M2 6l2 2 3-4m-5 13 2 2 3-4', timer:'M20.5 13.5a8.5 8.5 0 1 1-17 0 8.5 8.5 0 1 1 17 0ZM10 2h4M12 5V2m6 5 2-2m-8 8 3-3',
  flag:'M5 21V4q4-3 8 0t7 0v10q-3 3-7 0t-8 0', more:'M5 12h.1M12 12h.1M19 12h.1',
  bell:'M3 17h18c-5-6 0-13-9-13S8 11 3 17ZM10 21h4'
};
const icon = key => `<svg aria-hidden="true" viewBox="0 0 24 24" class="i ${key==='search'?'magnifier':key}"><path d="${paths[key]}"/></svg>`;
const button = (action, symbol, label, css='icon') => `<button type="button" class="${css}" title="${label}" aria-label="${label}" data-action="${action}">${icon(symbol)}</button>`;
const option = (value, label, current) => `<option value="${esc(value)}" ${value===current?'selected':''}>${esc(label)}</option>`;
document.querySelectorAll('[data-icon]').forEach(el => el.innerHTML = icon(el.dataset.icon));

const labels = {today:'Today',inbox:'Inbox',overdue:'Past days',tomorrow:'Tomorrow',week:'Next 7 days',all:'All tasks',completed:'Completed',trash:'Trash'};
const palette = ['#5dd9c8','#99b8e0','#cac8a7','#a4acd5','#9ac5b6','#9abbc5'];
const presets = ['Design','Development','Personal','Learning'];
const color = name => palette[presets.includes(name) ? presets.indexOf(name) : [...name].reduce((n,c)=>n+c.codePointAt(0),0)%palette.length];
function demo() {
  const deck = newDeck();
  const add = (title,direction,estimatedMinutes,day,hour,extra={}) =>
    saveTask(deck, {title,direction,estimatedMinutes,dueAt: day==null?null:dateAt(day,hour),...extra},dateAt(-7));
  const first = add('Design the new dashboard','Design',90,0,10,{priority:'urgent',
    subtasks:[{title:'Map the main sections',completedAt:dateAt(0,0)},'Sketch the layout','Review spacing']});
  add('Review pull requests','Development',45,0,12,{priority:'important',deadlineDay:dayKey(dateAt(1))});
  add('Read a chapter of Design Systems','Learning',30,0,14);
  add('Plan the weekend hike','Personal',30,0,17,{subtasks:['Choose a trail','Check the weather']});
  const done = add('Refine the color palette','Design',60,0,9);
  add('Fix the mobile navigation','Development',75,0,9,{completedAt:dateAt(0,0)});
  add('Explore icon ideas','Design',25,null);
  add('Book a climbing class','Personal',15,null);
  add('Organize project notes','Learning',20,-1,17);
  add('Prototype the task editor','Development',90,1,9);
  add('Schedule a design review','Design',30,1,12);
  add('Set up a reading list','Learning',20,3,16);
  [95,155,60,115,185,80].forEach((length,i)=>{
    focusStart(deck,first.id,dateAt(i-6,10));
    focusStop(deck,dateAt(i-6,10,length));
  });
  const now = new Date();
  const start = new Date(+now - 85 * 60000);
  focusStart(deck,done.id,start);
  focusStop(deck,now);
  toggleTask(deck,done.id,now);
  return {deck, samples:deck.tasks.map(t=>t.id)};
}

// Store the deck and sample ownership together. Never overwrite a corrupt or newer workspace.
const storageKey = 'taskdeck.web.v1';
const reminderKey = 'taskdeck.reminders.v1';
let reminderCheckpoint = [], lastCheckpoint = '', shownReminders = [], remindersSuspended = false;
let reminderLabels = [];
let nextAvailabilityAt = Infinity;
let saved = null, state, locked = false, pendingRefresh = false;
function decode(raw) {
  const data = decodeWorkspace(raw);
  data.slotGoal = matchingSlotGoal(data.deck, data.slotGoal);
  return data;
}
function warn(message) {
  $('#warning').dataset.message = message;
  $('#warning').textContent = ui(message);
  $('#warning').hidden = false;
}
function limitedStorage() {
  warn('This browser cannot coordinate saves across tabs. Edit TaskDeck in one tab at a time.');
}
try {
  saved = localStorage.getItem(storageKey);
  if (saved === null) {
    await withStorageLock(storageKey, () => {
      if (localStorage.getItem(storageKey) === null) {
        state = demo();
        saveWorkspace(localStorage, storageKey, null, state);
      }
    }, limitedStorage);
    saved = localStorage.getItem(storageKey);
  }
  if (saved !== null) {
    state = decode(saved);
    try { reminderCheckpoint = JSON.parse(sessionStorage.getItem(reminderKey)); }
    catch { /* A fresh tab starts with only future reminders. */ }
  } else throw new Error('Storage unavailable.');
} catch {
  if (saved !== null) {
    locked = true;
    state = {deck:newDeck(),samples:[]};
    warn('This workspace could not be read. Editing is disabled. Download the original data in Settings.');
  } else {
    state ??= demo();
    warn('Browser storage is unavailable. Changes only last until this page closes. Export a backup.');
  }
}
let view = 'today', direction = '', sort = 'default', selected = '', today = dayKey();
const viewsKey = 'taskdeck.savedViews.v1';
let priorityFilter = 'all', dateFilter = 'all', limitToList = false;
let captureReceipt = null;
let slotMinutes = null;
let deliveryUndo = null;
let scheduleUndo = null;
let recordUndo = null;
function clearRecordUndo() {
  deliveryUndo = null;
  scheduleUndo = null;
  recordUndo = null;
  $('#undoRecord')?.remove();
}
let toastTimeout;
function toast(message) {
  clearTimeout(toastTimeout);
  $('#toast').textContent = message;
  $('#toast').hidden = false;
  toastTimeout = setTimeout(()=>$('#toast').hidden=true,3600);
}
function error(message) {
  if (modal.open) $('#formError').textContent = ui(message);
  else toast(ui(message));
}
async function change(mutate, replacing = false) {
  try {
    if (locked) throw new Error('Workspace unavailable. Check Settings.');
    if (replacing && saved === null) throw new Error('Enable browser storage to save a recovery point before importing.');
    const expected = saved;
    const copy = structuredClone(state);
    if (mutate(copy.deck,copy) === false) return true;
    copy.slotGoal = matchingSlotGoal(copy.deck, copy.slotGoal);
    copy.weekly = replacing === true ? undefined : weeklyPreferences(copy.deck, copy.weekly);
    copy.daily = replacing === true ? undefined : dailyPreferences(copy.deck, copy.daily);
    if (saved !== null) {
      const written = await withStorageLock(storageKey, () => {
        if (saved !== expected) return false;
        const raw = saveWorkspace(localStorage, storageKey, expected, copy, replacing);
        if (raw === null) return false;
        saved = raw;
        state = copy;
        return true;
      }, limitedStorage);
      if (!written) {
        refreshWorkspace();
        throw new Error(modal.open ? draftWarning : 'Workspace changed. Review the latest tasks and try again.');
      }
    } else state = copy;
    if (replacing) {
      deliveryUndo = null;
      reminderCheckpoint = [];
      captureReceipt = null;
    }
    remindersSuspended = false;
    render();
    return true;
  } catch (e) { error(e.message); return false; }
}
const draftWarning = 'Another tab changed this workspace. Your changes were not saved. Copy any draft before closing this dialog to load the latest data.';
function refreshWorkspace() {
  if (locked || saved === null) return;
  try {
    // Storage events can arrive late or out of order. Only use the current value.
    const update = workspaceUpdate(localStorage, storageKey, saved, modal.open);
    if (!update) return;
    const {latest, deferred} = update;
    captureReceipt = null;
    $('#undoCapture').hidden = true;
    clearRecordUndo();
    if (deferred) {
      pendingRefresh = true;
      $('#loadResults')?.replaceChildren();
      suspendReminders();
      if (modal.open) error(draftWarning);
      return warn(latest === null ? 'This workspace was cleared elsewhere. Export a copy before reloading.' : draftWarning);
    }
    state = decode(latest);
    saved = latest;
    if (pendingRefresh) $('#warning').hidden = true;
    pendingRefresh = false;
    remindersSuspended = false;
    render();
  } catch {
    suspendReminders();
    warn('Could not load changes from another tab. Export a copy before reloading.');
  }
}
window.addEventListener('storage', e => {
  if (e.key === storageKey || e.key === null) refreshWorkspace();
});
window.addEventListener('pageshow', refreshWorkspace);
modal.addEventListener('close', () => { if (pendingRefresh) refreshWorkspace(); });
function complete(deck,copy,id) {
  const next = toggleTask(deck,id).generatedNextTaskID;
  if (next && copy.samples.includes(id) && !copy.samples.includes(next)) copy.samples.push(next);
}
const taskByID = id => state.deck.tasks.find(t=>t.id===id);
const directions = () => [...new Set(state.deck.tasks.filter(t=>!t.deletedAt).map(t=>t.direction).filter(Boolean))];
const query = () => $('#query').value.trim().toLowerCase();
function resetScroll() {
  $('.workspace').scrollTop = 0;
  window.scrollTo(0,0);
}
function navigate(list, filter='') {
  priorityFilter = dateFilter = 'all';
  slotMinutes = null;
  view=list;
  direction=filter;
  $('#query').value='';
  render();
  resetScroll();
}
function renderNav() {
  const language = $('[data-action="language"]');
  language.lang = tr('zh-Hans', 'en');
  language.textContent = tr('中文', 'English');
  const nav = Object.entries(labels).map(([key,label])=>{
    const count = tasksFor(state.deck,key).filter(t=>key==='trash'||key==='completed'||!t.completedAt).length;
    const active = view === key && !direction && !query();
    return `<button class="navitem ${active?'active':''}" aria-current="${active}" data-action="nav" data-view="${key}">${icon(key)}${ui(label)}<small>${count||''}</small></button>`;
  });
  $('#trash').innerHTML = nav.pop();
  $('#views').innerHTML = `<h3>${ui('Lists')}</h3>` + nav.join('');
  const projects = new Set(state.deck.tasks.filter(t=>t.project && !t.deletedAt && !t.completedAt).map(t=>t.project.id));
  $('#projectNav').innerHTML = icon('projects') + tr('Projects','项目') + `<small>${projects.size || ''}</small>`;
  const groups = directions();
  $('#directions').innerHTML = !groups.length?'':`<h3>${ui('Directions')}</h3>`+groups.map(name=>
    `<button class="navitem ${direction===name&&!query()?'active':''}" aria-current="${direction===name&&!query()}" data-action="direction" data-name="${esc(name)}">${icon('hash')}<span>${esc(name)}</span></button>`).join('');
  $('#example').innerHTML = state.samples.length?`<button class="demo" data-action="clear">${ui('Remove sample data')} ${icon('close')}</button>`:'';
  $('#trial').hidden = !state.samples.length;
}
function renderPlan() {
  const {planned,available,excess,completed,total} = budget(state.deck);
  const pct = Math.min(100, planned/state.deck.budgetMinutes*100);
  $('#planToggle').innerHTML = `${icon('down')}
    <span class="metric ${completed?'success':''}"><strong>${completed}/${total}</strong> ${ui('done')}</span>
    <span class="metric"><strong>${minutes(planned)}</strong> ${ui('planned')}</span>
    <span class="metric ${excess?'over':''}"><strong>${minutes(excess || available)}</strong> ${ui(excess?'over':'left')}</span>`;
  $('#planDetails').innerHTML = `<div class="budgetLine">
      <span>${ui('Daily budget')} <b>${minutes(state.deck.budgetMinutes)}</b></span>
      <span>${ui('Focused')} <b id="planFocused">${duration(focusedSeconds(state.deck,today))}</b></span>
      <button class="small" data-action="budget">${excess?ui('Replan'):ui('Edit budget')} ${icon('arrow')}</button>
    </div>
    <div class="progress" aria-hidden="true"><b style="width:${pct}%" class="${excess?'over':''}"></b></div>`;
}
$('#planToggle').onclick = () => {
  const details = $('#planDetails');
  details.hidden = !details.hidden;
  $('#planToggle').setAttribute('aria-expanded', String(!details.hidden));
};

function deadlineWarning(deadline, plan, availableAt) {
  if (!deadline) return '';
  const warnings = [];
  if (deadline < today) warnings.push(ui('Past deadline'));
  if (plan && plan > deadline) warnings.push(ui('Planned after deadline'));
  if (deadlineBeforeAvailability({availableAt,deadlineDay:deadline})) {
    warnings.push(tr('Deadline is before the earliest start','截止日早于最早可开始时间'));
  }
  return warnings.join(' · ');
}

function row(t) {
  const done = !!t.completedAt, active = t.id===state.deck.activeFocus?.taskID;
  const group = t.direction || ui('Uncategorized');
  const status = !t.project || done || t.deletedAt ? '' : readyForFocus(t,state.deck.tasks)
    ? tr('Ready','可开始') : isWaiting(t) ? tr('Waiting to start','等待开始') : tr('Waiting on prerequisites','等待前置任务');
  const projectInfo = status ? `<span class="deadline">${esc(t.project.name)} · ${status}</span>` : '';
  const shown = visibleStart(t,view === 'tomorrow' ? dayKey(dateAt(1)) : today);
  const planDay = shown && dayKey(shown);
  const overdue = !done && !t.deletedAt && planDay && planDay < today;
  const plan = t.dueAt ? ui('Plan ') + (planDay===today ? time(shown) : fmt(shown,{month:'short',day:'numeric'})) : ui('Inbox');
  const warning = done || t.deletedAt ? '' : deadlineWarning(t.deadlineDay, deadlineReference(t), t.availableAt);
  const early = t.dueAt && t.availableAt && t.dueAt < t.availableAt;
  const availability = !t.availableAt || done || t.deletedAt ? '' :
    `<span class="deadline${early?' late':''}">${isWaiting(t) ? tr('Waiting until ','等待至 ') : tr('Earliest start ','最早可开始 ')}${esc(reminderLabel(t.availableAt))}${early ? ' · '+tr('Plan is before the earliest start','计划早于最早可开始时间') : ''}</span>`;
  const deadline = !t.deadlineDay ? '' : `<span class="deadline${warning ? ' late' : ''}">${ui('Deadline')} ${t.deadlineDay}${warning ? ' · ' + warning : ''}</span>`;
  const past = !done && t.reminderAt && Date.parse(t.reminderAt) <= Date.now();
  const reminder = t.reminderAt ? `<span class="customReminder${past ? ' past' : ''}" data-reminder-at="${esc(t.reminderAt)}">
    ${icon('bell')}<span>${past ? ui('Past reminder') : ui('Reminder')} ${esc(reminderLabel(t.reminderAt))}</span></span>` : '';
  const skip = !done && t.recurrence !== 'none' && !t.generatedNextTaskID
    ? `<button type="button" class="small" data-action="skip" ${active ? 'disabled' : ''}
        title="${active ? ui('Finish focus before skipping') : ui('Move the plan, deadline and reminder to the next occurrence')}">${ui('Skip once')}</button>` : '';
  const steps = t.subtasks.length ? `<span>${icon('steps')}${t.subtasks.filter(s=>s.completedAt).length}/${t.subtasks.length}</span>` : '';
  const priority = t.priority==='normal'||done?'':`<span class="${t.priority}" role="img" aria-label="${ui(t.priority)}" title="${ui(t.priority)}">${icon('flag')}</span>`;
  const playing=active&&state.deck.activeFocus.runningSince;
  return `<article class="task ${done?'done':''} ${active?'current':''}" data-id="${t.id}">
    ${!t.deletedAt?button('toggle','check',done?ui('Reopen task'):ui('Complete task'),'toggle'):''}
    <button type="button" data-action="${t.deletedAt?'restore':'edit'}" class="taskName" title="${esc(t.title)}">
      <strong>${priority}<span>${esc(t.title)}</span></strong>
      <span class="meta"><span class="group">${esc(group)}</span>
      <span class="${overdue?'late':''}">${overdue ? ui('Past plan') + ' · ' : ''}${plan}</span>${active?`<span>${minutes(t.estimatedMinutes)} ${ui('est.')}</span>`:''}${steps}${t.recurrence!=='none'?icon('repeat'):''}${t.reminderEnabled&&!t.reminderAt?icon('bell'):''}</span>
      ${projectInfo}${availability}${deadline}${reminder}
    </button>
    ${t.deletedAt?`<button data-action="restore" class="small">${ui('Restore')}</button>`:`
    ${!done&&!t.dueAt?`<button data-action="schedule" class="small">${ui('Today')}</button>`:skip}
    ${active ? `<span class="length" id="rowClock"></span>` : `<span class="length">${minutes(displayMinutes(t,planDay))}</span>`}
    ${done?button('reopenEdit','edit',ui('Edit completed task')):button(playing?'pause':'play',playing?'pause':'play',playing?ui('Pause focus'):ui('Start focus'),'playTask')}`}
    </article>`;
}
function emptyList(filtering) {
  const title = filtering ? ui('No matching tasks') : {
    today: ui('Today is clear'), completed: ui('No completed tasks'), overdue: ui('No open tasks from past days'),
    trash: ui('Trash is empty'), inbox: ui('Inbox is empty')
  }[view] || ui('No tasks here yet');
  const detail = filtering ? ui('Try another search or clear the filters.') :
    view === 'trash' ? ui('Deleted tasks can be restored here.') :
    view === 'completed' ? ui('Finished tasks will appear here.') :
    view === 'overdue' ? ui('Past plans will appear here.') : ui('Use quick add below or open Add task.');
  return `<div class="empty">${icon(filtering?'search':view==='trash'?'trash':view==='overdue'?'completed':'inbox')}
    <strong>${title}</strong><span>${detail}</span></div>`;
}
let batchCandidates = [];

function renderList() {
  const q = query();
  $('#title').textContent = q?ui('Search results'):direction||ui(labels[view]);
  $('#date').textContent = fmt(new Date(),{weekday:'long',month:'long',day:'numeric'});
  $('#plan').hidden = !!q || !!direction || view!=='today';
  const now = new Date();
  nextAvailabilityAt = state.deck.tasks.reduce((earliest, task) =>
    isWaiting(task,now) ? Math.min(earliest,Date.parse(task.availableAt)) : earliest, Infinity);
  const matches = searchTasks(state.deck,{query:q, view, direction, limitToList},now);
  $('#searchScope').hidden = !q;
  $('#globalScope').textContent = tr('Everywhere','全局');
  $('#limitedScope').textContent = tr('Within ', '仅限 ') + (direction || ui(labels[view]));
  $('#globalScope').setAttribute('aria-pressed',String(!limitToList));
  $('#limitedScope').setAttribute('aria-pressed',String(limitToList));
  $('#undoCapture').hidden = !captureReceipt;
  $('#captureActions').hidden = locked;
  const tasks = matches.filter(t=>matchesTaskFilters(t, priorityFilter, dateFilter, now));
  const applied = [priorityFilter !== 'all' && ui(priorityFilters[priorityFilter]), dateFilter !== 'all' && ui(dateFilters[dateFilter])].filter(Boolean);
  $('#clearFilters').hidden = !applied.length;
  $('#filters').classList.toggle('applied', !!applied.length);
  if (sort==='estimate') tasks.sort((a,b)=>b.estimatedMinutes-a.estimatedMinutes);
  if (sort==='due') tasks.sort((a,b)=>(a.dueAt||'z').localeCompare(b.dueAt||'z'));
  if (sort==='newest') tasks.sort((a,b)=>b.createdAt.localeCompare(a.createdAt));
  const groupDone = !!q || view==='today';
  const shown = tasks.filter(t=>!groupDone||!t.completedAt);
  const finished = groupDone ? tasks.filter(t=>t.completedAt) : [];
  const heading = q ? ui('Matches') : view === 'completed' ? ui('Finished') : view === 'trash' ? ui('Deleted') : ui('Tasks');
  const summary = [heading, ...applied].join(' · ');
  $('#listName').textContent = applied.length ? applied.join(' · ') : heading;
  $('#listHeading .badge').textContent = shown.length;
  $('#listHeading').title = summary;
  $('#listHeading').setAttribute('aria-label', `${summary}, ${shown.length}`);
  $('#sort').value = sort;
  renderSlots();
  batchCandidates = shown.filter(task => !task.completedAt && !task.deletedAt && task.id !== state.deck.activeFocus?.taskID);
  $('#batchButton').hidden = !batchCandidates.length;
  const pins = (dailyPreferences(state.deck, state.daily)?.ids ?? []).map(taskByID);
  const step = view === 'today' && !q && !direction && !state.deck.activeFocus && nextProjectStep(state.deck,now);
  const suggest = step && !pins.some(task => task.id === step.id);
  $('#dailyPins').hidden = (!pins.length && !suggest) || !!applied.length;
  $('#dailyPins').innerHTML = pins.length ? `
    <div class="dailyHeading">
      <h3>${tr("Today's top 3", '今日重点')}</h3>
      <span>${pins.filter(task => task.completedAt).length}/${pins.length} ${tr('done', '已完成')}</span>
    </div>` + pins.map((task,index) => {
      const active = state.deck.activeFocus?.taskID === task.id;
      const running = active && !!state.deck.activeFocus.runningSince;
      const waiting = !active && !task.completedAt && !readyForFocus(task,state.deck.tasks,now);
      const action = active ? tr('Resume focus','继续专注') : state.deck.activeFocus ? tr('Switch focus','切换专注') : ui('Start focus');
      return `<div class="dailyChoice${task.completedAt ? ' isDone' : ''}" data-id="${task.id}">
        <span>${task.completedAt ? icon('check') : '0' + (index + 1)}</span>
        <strong title="${esc(task.title)}">${esc(task.title)}</strong>
        <time>${waiting ? (isWaiting(task,now) ? tr('Waiting','等待开始') : tr('Blocked','等待前置')) : minutes(task.estimatedMinutes)}</time>
        ${task.completedAt || waiting ? '' : running ? button('pause','pause',ui('Pause focus')) :
          button('play','play',esc(action + ' · ' + task.title))}
      </div>`;
    }).join('') : '';
  if (suggest) $('#dailyPins').insertAdjacentHTML('afterbegin',`<div class="dailyChoice projectStep" data-id="${step.id}">
    <span>↳</span>
    <strong title="${esc(step.project.name)} · ${esc(step.title)}">${tr('Project next step','项目下一步')} · ${esc(step.title)}</strong>
    <time>${minutes(step.estimatedMinutes)}</time>
    ${button('play','play',esc(ui('Start focus')+' · '+step.title))}
  </div>`);
  $('#list').innerHTML = shown.map(row).join('')+(finished.length?`<details open><summary>${icon('down')} ${ui('Completed')} <span class="badge">${finished.length}</span></summary>${finished.map(row).join('')}</details>`:'') +
    (tasks.length?'':emptyList(q || applied.length));
  // Partial renders from search and sorting also replace the paused timer.
  if ($('#rowClock') && $('#clock')) syncRowClock();
  reminderLabels = [...$('#list').querySelectorAll('.task:not(.done) [data-reminder-at]')]
    .map(label => ({label, at: Date.parse(label.dataset.reminderAt)}));
  $('#quick').hidden = !!q || ['trash','completed','overdue'].includes(view);
  renderQuickPreview();
}

function showSlots(open) {
  $('#slotOptions').hidden = !open;
  $('#slotToggle').setAttribute('aria-expanded', String(open));
}
function clearSlots() {
  slotMinutes = null;
  renderSlots();
}
function renderSlots() {
  const picker = $('#slotPicker'), results = $('#slotResults');
  picker.hidden = !!query() || !(view === 'today' || (view === 'all' && direction));
  if (picker.hidden) {
    slotMinutes = null;
    showSlots(false);
  }
  $('#slotToggle .slotLabel').textContent = slotMinutes ? slotMinutes + tr('m', '分') : ui('Available time');
  $('#slotToggle').setAttribute('aria-label', slotMinutes ? ui('Available time, {0} minutes', slotMinutes) : ui('Available time'));
  $('#slotToggle').classList.toggle('applied', !!slotMinutes);
  for (const control of picker.querySelectorAll('[data-minutes]')) {
    control.setAttribute('aria-pressed', String(Number(control.dataset.minutes) === slotMinutes));
  }
  results.hidden = picker.hidden || !slotMinutes;
  if (results.hidden) {
    results.replaceChildren();
    return;
  }
  const suggestions = slotSuggestions(state.deck, slotMinutes)
    .filter(({task}) => (!direction || task.direction === direction) && matchesTaskFilters(task, priorityFilter, dateFilter)).slice(0, 3);
  const action = state.deck.activeFocus ? ui('Switch focus to') : ui('Start focus on');
  const hadFocus = results.contains(document.activeElement);
  results.innerHTML = suggestions.length ? suggestions.map(({task, remainingSeconds}) => {
    const remaining = ui('{0}m left', Math.ceil(remainingSeconds / 60));
    const when = !task.dueAt ? ui('Inbox') : dayKey(visibleStart(task,today)) === today ? ui('Today') : ui('Past days');
    const label = `${action} ${task.title} · ${when} · ${remaining}`;
    return `<button type="button" class="slotMatch" data-id="${task.id}" data-action="play"
        title="${esc(label)}" aria-label="${esc(label)}">
      ${icon('play')}<span class="slotName">${esc(task.title)}</span>
      <span>${when}</span><strong>${remaining}</strong>
    </button>`;
  }).join('') : `<p>${ui('No tasks fit {0} minutes. Try another time.', slotMinutes)}</p>`;
  if (hadFocus) $('#slotToggle').focus({preventScroll:true});
}

function targetDay() {
  return view==='inbox'?null:dateAt(view==='tomorrow'?1:0);
}
const openTasks = () => tasksFor(state.deck,'all');
const taskOptions = (tasks,id) => tasks.map(t=>option(t.id,t.title,id)).join('');
// The dock is a second view of the existing timer. Its controls use the
// same actions and its clock is updated by the same tick as the task row.
function installFocusDock() {
  const bar = $('#focusDock'), handle = $('#focusHandle'), panel = $('#focusDockPanel');
  const pin = $('#dockPin'), playButton = $('#dockPlay'), jump = $('#jump');
  const dock = createFocusDock(({active,open,pinned}) => {
    const session = state.deck.activeFocus;
    bar.hidden = !active;
    bar.classList.toggle('expanded',open);
    bar.classList.toggle('paused',active && !session?.runningSince);
    panel.hidden = !open;
    if (!open) dismissExtension();
    handle.hidden = open;
    handle.setAttribute('aria-expanded',String(open));
    // Remove task text even from the hidden subtree and accessible names.
    $('.jumpTask').textContent = open ? session?.taskTitle ?? '' : '';
    pin.setAttribute('aria-pressed',String(pinned));
    pin.lastElementChild.textContent = ui(pinned ? 'Pinned' : 'Pin');
    pin.title = ui(pinned ? 'Unpin focus bar' : 'Pin focus bar');
    const running = !!session?.runningSince;
    const action = running ? 'pause' : 'play';
    if (playButton.dataset.action !== action) {
      playButton.dataset.action = action;
      playButton.innerHTML = icon(action);
    }
    playButton.title = running ? ui('Pause focus') : tr('Resume focus','继续专注');
    playButton.setAttribute('aria-label',playButton.title);
  });
  let hoverDelay, pointer = false;
  function cancelHover() { clearTimeout(hoverDelay); }
  bar.addEventListener('pointerenter', e => {
    if (e.pointerType === 'touch') return;
    cancelHover();
    // Give a direct click on the handle precedence over hover expansion.
    if (panel.hidden) hoverDelay = setTimeout(() => dock.pointer(true), 150);
    else dock.pointer(true);
  });
  bar.addEventListener('pointerleave', e => {
    if (e.pointerType === 'touch') return;
    cancelHover();
    dock.pointer(false);
  });
  bar.addEventListener('pointerdown', () => {
    cancelHover();
    pointer = true;
    dock.keyboard(false);
  });
  bar.addEventListener('focusin', e => {
    if (e.target !== handle && !pointer) dock.keyboard(true);
  });
  bar.addEventListener('focusout', e => {
    if (e.target !== handle && !bar.contains(e.relatedTarget)) dock.keyboard(false);
  });
  document.addEventListener('keydown', () => { pointer = false; }, true);
  bar.addEventListener('keydown', e => {
    if (panel.hidden) return;
    if (e.key === 'Escape' && !$('#extensionReview').hidden) {
      e.preventDefault();
      e.stopPropagation();
      dismissExtension();
      $('#dockExtend').focus({preventScroll:true});
      return;
    }
    if (e.key === 'Escape' && pin.getAttribute('aria-pressed') !== 'true') {
      e.preventDefault();
      e.stopPropagation();
      dock.dismiss();
      handle.focus({preventScroll:true});
    } else dock.keyboard(true);
  });
  handle.onclick = e => {
    cancelHover();
    if (e.detail === 0) {
      pointer = false;
      dock.keyboard(true);
      jump.focus({preventScroll:true});
    } else if (e.pointerType === 'mouse' && bar.matches(':hover')) {
      dock.pointer(true);
    } else dock.reveal();
  };
  pin.onclick = () => {
    if (!dock.togglePin()) toast(ui('Pin setting only applies to this tab.'));
  };
  function leave() {
    cancelHover();
    dock.dismiss();
  }
  window.addEventListener('blur',leave);
  document.addEventListener('visibilitychange', () => { if (document.hidden) leave(); });
  window.addEventListener('storage', e => { if (e.key === focusDockKey || e.key === null) dock.load(); });
  return dock;
}
const focusDock = installFocusDock();

function renderFocus() {
  dismissExtension();
  const active=state.deck.activeFocus;
  const now = new Date();
  const choices = openTasks().filter(task => task.id === active?.taskID || readyForFocus(task,state.deck.tasks,now));
  const first = tasksFor(state.deck,'today',now).find(task => readyForFocus(task,state.deck.tasks,now));
  selected = active?.taskID || choices.find(t=>t.id===selected)?.id || first?.id || choices[0]?.id || '';
  const task=taskByID(selected);
  const block = matchingSlotGoal(state.deck,state.slotGoal)?.block;
  const marks = Array.from({length:60},(_,i)=>`<path transform="rotate(${i*6} 100 100)" d="M100 12v${i%5===0?8:4}"/>`).join('');
  $('#focus').classList.toggle('active', !!active);
  $('#focus').innerHTML=`<div class="sectionTitle"><h2>${icon('timer')} ${ui('Focus timer')}</h2>${button('timer','settings',ui('Timer settings'))}</div>
    <div class="dial">
      <svg viewBox="0 0 200 200" aria-hidden="true">
        <circle cx="100" cy="100" r="96" stroke="var(--line)" stroke-width="3" fill="none"/>
        <g stroke="#445461" stroke-width="1.5">${marks}</g>
        <circle transform="rotate(-90 100 100)" id="arc" cx="100" cy="100" r="96" stroke="currentColor" stroke-width="3" fill="none" stroke-linecap="round" pathLength="100" stroke-dasharray="100"/>
      </svg>
      <div class="digits"><b id="clock"></b><span id="clockLabel"></span></div>
    </div>
    ${task?`<label class="picker"><span>${esc(task.title)}</span>${icon('down')}
      <select id="choose" aria-label="${ui('Choose focus task')}">${taskOptions(choices,selected)}</select></label>`:''}
    <div class="actions">${!task?`<p>${openTasks().length ? tr('Waiting on prerequisites or start times.','等待前置任务或最早可开始时间。') : ui('Add a task to start a focus session.')}</p>`:
    `<button class="secondary focusAction" data-action="${active?.runningSince?'pause':'play'}">${icon(active?.runningSince?'pause':'play')}${!active?ui('Start focus'):active.runningSince?ui('Pause'):ui('Resume')}</button>
    ${active?button('stop','stop',ui('Finish focus'),'secondary'):''}`}</div>
    ${block ? `<div class="blockTools"><span id="blockStatus"></span><button type="button" data-action="extendBlock" class="small">${ui('+5m')}</button></div>` : ''}
    ${active&&task.subtasks.length?`<div class="liveSteps">${task.subtasks.map((s,i)=>`<label><input type="checkbox" data-step="${i}" ${s.completedAt?'checked':''}>${esc(s.title)}</label>`).join('')}</div>`:''}`;
  focusDock.session(active ? active.taskID + ':' + active.initiatedAt : '');
  tick();
}
let calendarIntervals = [], busyNotice = '';
let goal = 25, clockMode = 'countdown', announced = '';
function syncRowClock() {
  const timer = $('#rowClock');
  if (!timer) return;
  timer.textContent = $('#clock').textContent;
  timer.setAttribute('aria-label', $('#clockLabel').textContent + ' ' + timer.textContent);
}
function tick() {
  const sec = elapsed(state.deck);
  const active = state.deck.activeFocus;
  const {limit, countdown} = focusTimerTarget(state.deck, state.slotGoal, clockMode, goal, taskByID(selected)?.estimatedMinutes);
  const left = countdown ? Math.abs(limit-sec) : sec;
  const over = countdown && sec>limit;
  const display = (over?'+':'')+pad(Math.floor(left/60))+':'+pad(left%60);
  $('#clock').textContent = display;
  $('#clock').classList.toggle('long',display.length>5);
  $('#clockLabel').textContent = !active?(countdown?ui('Focus'):ui('Stopwatch')):!active.runningSince?ui('Paused'):over?ui('Overtime'):ui('Focusing');
  syncRowClock();
  $('#arc').style.strokeDashoffset=String(100*Math.min(1,sec/limit));
  const block = matchingSlotGoal(state.deck, state.slotGoal)?.block;
  const marker = block ? `${block.number}/${block.count} · ` : '';
  $('#dockExtend').hidden = !block;
  let hint = '';
  if (block) {
    const now = Date.now();
    const upcoming = calendarIntervals.find(row => Date.parse(row.endAt) > now);
    if (upcoming) {
      const until = Math.ceil((Date.parse(upcoming.startAt) - now) / 60000);
      if (until <= 60) hint = until <= 0 ? tr('Busy now','正值忙时')
        : tr('Busy in '+until+'m', until+' 分钟后忙时');
      const key = active.initiatedAt + '/' + upcoming.startAt;
      if (hint && until <= 5 && busyNotice !== key && active.runningSince) {
        busyNotice = key;
        toast(hint);
      }
    }
    if (!$('#focusDockPanel').hidden) $('.jumpTask').textContent = hint || active.taskTitle;
    $('#blockStatus').textContent = marker + (hint || tr('Block target ','本段目标 ') + duration(limit));
    for (const button of document.querySelectorAll('[data-action="extendBlock"]')) {
      button.disabled = Math.max(sec,limit) > 3600*60-300;
      button.title = tr('Extend this block by 5 minutes without moving the plan','本段加时 5 分钟，保留原计划');
    }
  }
  $('#jump strong').textContent = marker + display;
  $('#jump').setAttribute('aria-label', ui('Go to focus timer') + ' · ' + marker + $('#clockLabel').textContent + ' ' + display + ' ' + hint);
  $('#focusDock').classList.toggle('overtime', !!active?.runningSince && over);
  const run = active ? active.taskID + ':' + active.initiatedAt + ':' + limit : '';
  if (!active) announced = '';
  if (active && countdown && sec>=limit && announced!==run) {
    announced = run;
    toast(ui('Focus goal reached. Finish your session or keep going.'));
  }
}
function renderActivity() {
  const week=Array.from({length:7},(_,i)=>dateAt(i-6));
  const data=week.map(d=>focusedSeconds(state.deck,dayKey(d)));
  const max=Math.max(1,...data);
  $('#planFocused').textContent = duration(data[6]);
  $('#activityChart').innerHTML=`<div class="stats"><strong class="${data[6]?'':'zero'}">${duration(data[6])}</strong><span>${ui('focused today')}</span></div>
    <div class="chart">${week.map((d,i)=>`<div class="bar ${data[i]?'':'zero'}" title="${fmt(d,{weekday:'short',day:'numeric',month:'short'})} · ${duration(data[i])}">
      <div><b style="height:${data[i]/max*100}%"></b></div>${fmt(d,{weekday:'short'})}</div>`).join('')}</div>`;
}
function render() {
  renderNav();
  renderPlan();
  renderList();
  renderFocus();
  renderActivity();
  refreshReminders();
}
function dialog(title,body,save,onSubmit,extra='') {
  modal.innerHTML=`<form><div class="sectionTitle"><h2 id="modalTitle">${title}</h2>${button('close','close',ui('Close'))}</div>
    ${body}<p role="alert" id="formError"></p>
    ${save?`<footer>${extra}<button type="button" data-action="close" class="secondary">${ui('Cancel')}</button><button type="submit" class="primary">${save}</button></footer>`:''}</form>`;
  const form=$('#modal form');
  form.onsubmit=async e=>{
    e.preventDefault();
    if (form.inert || !onSubmit) return;
    const data = new FormData(form);
    form.inert = true;
    try {
      if (await onSubmit(data) === true && form.isConnected) modal.close();
    } finally { form.inert = false; }
  };
  modal.oncancel = event => { if (form.inert) event.preventDefault(); };
  if(!modal.open) modal.showModal();
  modal.scrollTop=0;
  $('#modal [autofocus]')?.focus();
  return form;
}

async function play(id, slot) {
  if (id && state.deck.activeFocus && state.deck.activeFocus.taskID !== id) return finish(id, slot);
  const target = id || selected;
  const success = await change((deck, copy) => {
    if (slot) copy.slotGoal = startSlotFocus(deck, target, slot);
    else focusStart(deck, target);
  });
  if (success && slot) clearSlots();
}

function dismissExtension() {
  const review = $('#extensionReview');
  if (review.hidden) return;
  review.hidden = true;
  review.replaceChildren();
  focusDock.keyboard(false);
}

async function extendBlockTimer() {
  const preview = reviewBlockExtension(state, calendarIntervals);
  if (!preview) return;
  const initial = JSON.stringify([state.deck.activeFocus,state.slotGoal]);
  const signature = hit => hit && JSON.stringify([hit.source,hit.id,hit.title,hit.from,hit.to]);
  const apply = limit => change((deck,copy) => {
    const extra = reviewBlockExtension(copy,calendarIntervals);
    if (!extra || JSON.stringify([deck.activeFocus,copy.slotGoal]) !== initial ||
        signature(extra.conflict) !== signature(preview.conflict) || limit && !extra.conflict?.cap) {
      throw new Error('This task changed. Reopen Planner.');
    }
    copy.slotGoal.seconds = limit ? extra.conflict.cap : extra.seconds;
  });
  if (!preview.busy) return apply(false);
  const hit = preview.conflict;
  const name = hit.source === 'calendar' ? tr('Calendar busy','日历忙时')
    : (hit.source === 'projection' ? tr('Projected repeat ','预计重复 ') : '') + hit.title;
  const text = time(hit.from) + ' · ' + name + ' · ' + tr(hit.minutes + ' min overlap','重叠 ' + hit.minutes + ' 分钟');
  const review = $('#extensionReview');
  focusDock.keyboard(true);
  review.hidden = false;
  review.innerHTML = `<span>${esc(text)}</span><button type="button" class="secondary" data-decision="cancel">${ui('Cancel')}</button>
    ${hit.cap ? `<button type="button" class="secondary" data-decision="limit">${tr('Until next','加到空档结束')}</button>` : ''}
    <button type="button" class="primary" data-decision="approve">${tr('Extend anyway','仍要加时')}</button>`;
  review.querySelector('button').focus({preventScroll:true});
  for (const option of review.querySelectorAll('button')) option.onclick = () => {
    const decision = option.dataset.decision;
    dismissExtension();
    $('#dockExtend').focus({preventScroll:true});
    if (decision !== 'cancel') apply(decision === 'limit');
  };
}

function workLeftField(task) {
  if (!task || task.completedAt || task.deletedAt) return '';
  const recorded = state.deck.focusSessions.reduce((n,s) => n + (s.taskID === task.id ? s.durationSeconds : 0),0);
  const live = state.deck.activeFocus?.taskID === task.id ? state.deck.activeFocus.runningSince : null;
  const seconds = recorded + (live ? Math.max(0,Math.floor((Date.now()-Date.parse(live))/1000)) : 0);
  const exhausted = seconds >= task.estimatedMinutes * 60;
  return `<details data-work-left ${exhausted ? 'open' : ''}>
    <summary>${tr('Work left','还需多久')}${exhausted ? tr(' · Current estimate reached',' · 已用完当前估时') : ''}</summary>
    <label>${tr('Minutes still needed','剩余分钟')}<input name="remainingMinutes" type="number" min="1" max="3600" placeholder="${tr('Unsure','暂不确定')}"></label>
    <div class="shortcuts">${[15,30].map(n=>`<button type="button" class="small" data-left="${n}">${minutes(n)}</button>`).join('')}</div>
    <p>${tr('New total includes recorded time rounded up to full minutes. Bookings and the original estimate stay intact.',
      '新总估时包含向上取整到分钟的已记录时间。保留原计划和初始估时。')}
      ${task.recurrence === 'none' ? '' : tr('The next repeat uses the new total.', '下次重复沿用新总估时。')}</p>
  </details>`;
}

function bindWorkLeft(form) {
  const field = form.elements.remainingMinutes;
  if (!field) return;
  const complete = form.elements.complete;
  const estimate = form.elements.estimatedMinutes;
  const update = () => {
    if (estimate) estimate.readOnly = field.value !== '';
    if (complete) complete.disabled = field.value !== '';
  };
  if (complete) complete.addEventListener('change', () => {
    form.querySelector('[data-work-left]').hidden = complete.checked;
  });
  field.addEventListener('input',update);
  for (const button of form.querySelectorAll('[data-left]')) button.onclick = () => {
    field.value = button.dataset.left;
    update();
  };
}

function finish(next='', slot=null) {
  const active=state.deck.activeFocus;
  if(!active) return;
  const others=openTasks().filter(t=>t.id!==active.taskID && (t.id===next || readyForFocus(t,state.deck.tasks)));
  const block = matchingSlotGoal(state.deck, state.slotGoal)?.block;
  const form = dialog(block ? tr('Block focus','本段专注') : ui('Finish focus'),`<p>${esc(active.taskTitle)} · ${duration(elapsed(state.deck))}</p>
    <label>${ui('Outcome')}<textarea name="note" placeholder="${ui('What did you get done?')}" rows="3"></textarea></label>
    ${workLeftField(taskByID(active.taskID))}
    <label class="inline"><input type="checkbox" name="complete">${block ? tr('Complete entire task','完成整项任务') : ui('Complete this task')}</label>
    <label>${ui('Up next')}<select name="next">${option('',ui('Stop focusing'),next)}${taskOptions(others,next)}</select></label>`,ui('Finish'),async data=>{
    const success = await change((deck,copy)=>{
      const now=new Date();
      const chosen = data.get('next');
      if (chosen && !data.has('complete')) rememberBlock(copy, now);
      focusStop(deck,now,data.get('note'));
      if(data.has('complete')) complete(deck,copy,active.taskID);
      else if (data.get('remainingMinutes')) reviseRemaining(deck,active.taskID,Number(data.get('remainingMinutes')));
      if (slot && chosen === next) copy.slotGoal = startSlotFocus(deck, chosen, slot, now);
      else if (chosen) focusStart(deck, chosen, now);
    });
    if (success && slot && data.get('next')) clearSlots();
    return success;
  });
  bindWorkLeft(form);
  if (block) {
    const box = form.elements.complete;
    box.onchange = () => {
      form.querySelector('[type="submit"]').textContent = box.checked
        ? tr('Complete entire task','完成整项任务') : tr('Finish this block','结束本段');
    };
    box.onchange();
  }
}
function timerSettings() {
  const form=dialog(ui('Timer settings'),`<label>${ui('Timer mode')}<select name="mode">
    ${option('countdown',ui('Fixed focus goal'),clockMode)}${option('task',ui('Use task estimate'),clockMode)}${option('stopwatch',ui('Stopwatch'),clockMode)}
    </select></label><label>${ui('Focus goal (minutes)')}<input type="number" min="1" max="3600" name="goal" value="${goal}" required></label>
    <p>${ui('Starting a suggestion counts down its remaining time for that session only. The timer keeps recording until you pause or finish.')}</p>`,ui('Save'),data=>{
      goal=Number(data.get('goal')||goal);
      clockMode=data.get('mode');
      try {localStorage.setItem('taskdeck.timer.v1',JSON.stringify({goal,clockMode}));} catch {toast(ui('Timer settings only apply to this tab.'));}
      tick();
      return true;
    });
  form.elements.mode.onchange=()=>form.elements.goal.disabled = form.elements.mode.value!=='countdown';
  form.elements.mode.onchange();
}
try {
  const prefs=JSON.parse(localStorage.getItem('taskdeck.timer.v1'));
  if(prefs && ['stopwatch','task','countdown'].includes(prefs.clockMode) && Number.isInteger(prefs.goal) && prefs.goal>0 && prefs.goal<=3600) {
    goal=prefs.goal;
    clockMode=prefs.clockMode;
  }
} catch { /* Timer preferences are optional. */ }
function download(filename,text,type='text/plain') {
  const link=document.createElement('a');
  link.href=URL.createObjectURL(new Blob([text],{type}));
  link.download=filename;
  link.click();
  setTimeout(()=>URL.revokeObjectURL(link.href),30000);
}
function workspaceSummary(title, deck) {
  const trash = deck.tasks.filter(task => task.deletedAt).length;
  const done = deck.tasks.filter(task => task.completedAt && !task.deletedAt).length;
  const active = deck.activeFocus;
  return `<div class="recordSummary"><strong>${title}</strong>
    <p>${ui('{0} open · {1} done · {2} in Trash', deck.tasks.length - trash - done, done, trash)}</p>
    <p>${ui('{0} focus records · {1} daily budget', deck.focusSessions.length, minutes(deck.budgetMinutes))}</p>
    <p>${active ? (active.runningSince ? ui('Running') : ui('Paused')) + ' · ' + esc(active.taskTitle) : ui('No active timer')}</p></div>`;
}
function confirmWorkspace(replacement, mode) {
  const restore = mode === 'restore';
  const legacy = mode === 'legacy';
  const scope = legacy
    ? ui('Legacy task list. Only tasks, including Trash, will be replaced. Focus history and daily budget stay here.')
    : ui('Tasks, Trash, focus history, timer and daily budget will be replaced.');
  const timing = snapshotTiming(replacement);
  const block = replacement.slotGoal?.block;
  const remaining = block ? Math.max(0,replacement.slotGoal.seconds-(timing?.saved ?? elapsed(replacement.deck))) : 0;
  const handoff = mode !== 'archive' || !replacement.deck.activeFocus ? '' : block
    ? tr(`Block ${block.number} of ${block.count} · ${recordDuration(remaining)} remaining at snapshot`,
        `第 ${block.number} 段，共 ${block.count} 段 · 快照剩余 ${recordDuration(remaining)}`)
    : tr('No matching block. The timer will be restored as a regular focus session.',
         '没有匹配的分段信息。将保留计时，按普通专注恢复。');
  const timerChoice = !timing ? '' : `<div class="recordSummary">
    <strong>${tr('Running timer in this copy','备份中仍有计时')}</strong>
    <p>${timing.trusted ? esc(recordLocal(timing.at).replace('T',' '))+' · '+tr('At snapshot','快照已用')+' '+recordDuration(timing.saved)+' · '+tr('Gap','相隔')+' '+recordDuration(timing.gap)
      : tr('Snapshot time is missing or inconsistent. Choose how to handle the running interval.','快照时间缺失或异常，请选择如何处理运行中的时段。')}</p>
    <label class="inline"><input type="radio" name="snapshotChoice" required value="${timing.trusted?'pause':'saved'}" ${timing.trusted?'checked':''}>
      ${timing.trusted?tr('Pause at snapshot','暂停在快照时刻'):tr('Pause and keep only previously accumulated time','暂停，只保留之前已累计的时长')+' · '+recordDuration(timing.saved)}</label>
    <label class="inline"><input type="radio" name="snapshotChoice" value="continue">
      ${tr('Keep running and include the gap','继续计时并计入间隔')} · ${recordDuration(timing.live)}</label></div>`;
  const form = dialog(restore ? ui('Restore previous workspace?') : ui('Replace workspace?'), `
    <p>${scope}</p>${timerChoice}${handoff ? `<p>${esc(handoff)}</p>` : ''}
    <p>${restore
      ? tr('Daily priorities and weekly goals come from this recovery point. Only current, valid choices are kept. Older copies may have none.', '今日重点和周目标将以本机恢复点为准，只保留日期和任务仍有效的选择。旧恢复点可能没有这些记录。')
      : tr('Replacing clears daily priorities and weekly goals. You can restore them with this browser’s recovery point.', '外部导入会重置今日重点和周目标。可从本浏览器的恢复点撤销。')}</p>
    ${state.sharedOriginal ? `<p>${tr('The saved original shared file stays in Settings.', '设置中的共享文件原件会单独保留。')}</p>` : ''}
    ${state.commitments || replacement.commitments ? `<p>${tr(
      'Saved weekly plans stay with their local workspace. JSON imports start without them.',
      '已确认的每周计划仅跟随本机工作区。导入的 JSON 不带这些计划。')}</p>` : ''}
    <div class="pair">
      ${workspaceSummary(ui('Current'), state.deck)}
      ${workspaceSummary(timing ? tr('In the snapshot','快照中的状态') : restore ? ui('After restore') : ui('After import'), replacement.deck)}
    </div>
    <p>${ui('The current workspace, including samples, will become your only recovery point in this browser.')}</p>
    <button type="button" class="secondary" data-action="backup">${ui('Back up current data')}</button>`,
    restore ? ui('Restore') : legacy ? ui('Replace tasks') : ui('Replace workspace'), async data => {
      const ok = await change((deck, copy) => {
        Object.assign(copy, replaceWorkspace(copy, replacement, data.get('snapshotChoice') ?? 'pause'));
      }, restore ? 'restore' : true);
      if (ok) {
        clearRecordUndo();
        navigate('today');
        toast(restore ? ui('Workspace restored.') : ui('Backup imported. Restore the previous workspace in Settings.'));
      }
      return ok;
    });
  form.querySelector('footer [data-action=close]').focus();
}
function switchLanguage(next) {
  const savedChoice = selectLanguage(next);
  translateShell();
  const warning = $('#warning');
  if (!warning.hidden && warning.dataset.message) warning.textContent = ui(warning.dataset.message);
  $('#toast').hidden = true;
  shownReminders = [];
  render();
  if (modal.open) {
    dataDialog();
    $('#languageChoice').focus();
  }
  if (!savedChoice) error(ui('Language only changed for this tab.'));
}
modal.addEventListener('change', event => {
  if (event.target.id === 'languageChoice') switchLanguage(event.target.value);
});
function originalDetails(original) {
  const name = original.name || tr('Unknown file', '未知文件名');
  const stamp = Number.isFinite(Date.parse(original.savedAt))
    ? recordLocal(original.savedAt).replace('T',' ') : tr('Time unknown', '保存时间未知');
  return `<div class="recordSummary"><strong>${tr('Original before write-back', '回写前的原件')}</strong>
    <p>${esc(String(name))} · ${esc(stamp)}</p>
    <button type="button" class="secondary" id="downloadOriginal">${tr('Download original shared file', '下载共享文件原件')}</button></div>`;
}

function offerOriginal(form, original) {
  const button = form.querySelector('#downloadOriginal');
  if (button) button.onclick = () => download('TaskDeck-before-merge.json', original.source, 'application/json');
}

function dataDialog() {
  const language = `<label class="languageChoice">${ui('Language')}
    <select id="languageChoice">
      <option lang="en" value="en" ${tr('selected', '')}>English</option>
      <option lang="zh-Hans" value="zh-Hans" ${tr('', 'selected')}>简体中文</option>
    </select>
  </label>`;
  if(locked) {
    dialog(ui('Recover workspace'),`${language}<p>${ui('The saved data could not be read. Download a copy before clearing your browser storage.')}</p><button type="button" class="secondary" data-action="backup">${ui('Download original data')}</button>`);
    return;
  }
  const point = state.recovery;
  const sample = state.samples.includes(state.deck.activeFocus?.taskID);
  const timer = !sample && state.deck.activeFocus;
  const block = timer && transferableBlock(state.deck,state.slotGoal);
  const staleBlock = timer && !block && matchingSlotGoal(state.deck,state.slotGoal)?.block;
  const handoffLabel = timer?.runningSince ? tr('Pause and hand off JSON','暂停并交接 JSON') : tr('Export handoff JSON','导出交接 JSON');
  const form=dialog(ui('Workspace settings'),`${language}<p>${ui('Tasks and focus history stay in this browser. Export JSON before switching devices or clearing site data.')}</p>
    <div class="shortcuts"><button type="button" class="secondary" data-action="budget">${ui('Daily budget')}</button>
    <button type="button" class="secondary" data-action="timer">${ui('Timer settings')}</button></div>
    ${state.samples.length?`<p>${state.samples.length} · ${ui('Sample tasks and their focus history are excluded from backups.')}</p><button class="small" type="button" data-action="clear">${ui('Remove sample data')}</button>`:''}
    ${state.deck.tasks.some(t => t.availableAt) ? `<p>${tr('Backups with earliest starts require TaskDeck 3.21 or later.', '含最早开始时间的备份需要 TaskDeck 3.21 或更高版本。')}</p>` :
      state.deck.tasks.some(t => t.recurrenceOriginAt) ? `<p>${tr('Backups with one-off moves require TaskDeck 3.19 or later.', '含单次改期的备份需要 TaskDeck 3.19 或更高版本。')}</p>` : ''}
    <button type="button" class="primary" data-action="backup">${icon('data')} ${ui('Export JSON')}</button>
    ${timer && !staleBlock ? `<button type="button" class="secondary" id="exportBlock">${handoffLabel}${block ? tr(' · Block ',' · 第 ') + block.number + '/' + block.count + tr('',' 段') : ''}</button>
      <p>${tr('Saving pauses this timer. Back up the other device before using Import JSON to replace its workspace. Resume on one device only.',
             '保存时暂停本机计时。请先备份另一端，再用「导入 JSON」替换其工作区。只在一端继续计时。')}</p>`
      : staleBlock ? `<p>${tr('The schedule no longer matches this block. A regular backup preserves the timer and goal.',
                  '当前排期与专注段不匹配。普通 JSON 仅保留计时和目标。')}</p>` : ''}
    <div class="sectionTitle">${tr('Merge across devices', '跨设备合并')}</div>
    <p>${tr('Export JSON on the other device. Select it here to compare tasks, Trash and focus history without replacing this workspace. No account or upload.', '在另一端导出 JSON，选取文件即可对比任务、回收站和专注记录，保留本机独有数据。无需账号，文件不会上传。')}</p>
    <label>${tr('Merge a local copy', '合并本地副本')}<input type="file" id="mergeFile" accept=".json,application/json"></label>
    ${typeof window.showOpenFilePicker === 'function' ? `<button type="button" class="secondary" id="sharedFile">${tr('Open a shared JSON file', '打开共享 JSON 文件')}</button>` : ''}
    ${state.sharedOriginal ? `${originalDetails(state.sharedOriginal)}
      <p>${tr('Kept separately from the recovery point. Clearing site data removes this copy.', '原件与工作区恢复点分别保存。清除站点数据也会清除此副本。')}</p>
      <button type="button" class="small" id="discardOriginal">${tr('Delete local original', '删除本机原件副本')}</button>` : ''}
    ${point ? `<div class="sectionTitle">${ui('Recovery point')}</div>
      <p>${ui('Saved before the last import, merge or restore. Only available in this browser.')}</p>
      <div class="shortcuts"><button type="button" class="secondary" id="restoreWorkspace">${ui('Restore previous workspace')}</button>
      <button type="button" class="secondary" id="downloadRecovery">${tr('Export recovery point', '导出恢复点')}</button>
      <button type="button" class="small" id="discardRecovery">${ui('Delete recovery point')}</button></div>` : ''}
    <div class="sectionTitle">${tr('Replace from a backup', '从备份替换')}</div>
    <label>${ui('Import a TaskDeck JSON backup')}<input type="file" id="upload" accept=".json,application/json"></label>`);
  if (timer && !staleBlock) $('#exportBlock').onclick = async () => {
    if (form.inert) return;
    if (saved === null) return error(tr('Enable browser storage to save the pause before handing off.',
                                       '请先启用浏览器存储以保存暂停记录，再交接。'));
    if (pendingRefresh || JSON.stringify(block) !== JSON.stringify(transferableBlock(state.deck,state.slotGoal))) {
      return error(tr('The timer changed. Reopen settings.','计时已变更，请重新打开设置。'));
    }
    form.inert = true;
    try {
      if (!await change((deck,copy) => pauseForHandoff(copy,timer))) return;
      download(`TaskDeck-handoff-${dayKey()}.taskdeck.json`,
        serializeDeck(withoutSamples(state),state.slotGoal,{includeCurrentBlock:true}),'application/json');
      modal.close();
      toast(tr('Timer paused. Check Downloads for the handoff JSON.', '计时已暂停，请在下载中确认交接 JSON。'));
    } catch {
      dataDialog();
      error(tr('Download failed. The timer is paused. Retry or resume.','下载失败。计时已暂停，可重试或继续。'));
    } finally { form.inert = false; }
  };
  $('#mergeFile').onchange = async e => {
    const file = e.target.files[0];
    if (file) await openFileMerge(form, file);
    e.target.value = '';
  };
  const sharedButton = $('#sharedFile');
  if (sharedButton) sharedButton.onclick = () => openFileMerge(form);
  if (state.sharedOriginal) {
    const stored = state.sharedOriginal;
    offerOriginal(form, stored);
    $('#discardOriginal').onclick = () => {
      const confirm = dialog(tr('Delete the saved original?', '删除保留的原件副本？'),
        `${originalDetails(stored)}<p>${tr('Only the browser copy will be deleted. The shared file and recovery point stay intact.', '只删除浏览器中的原件副本。共享文件和工作区恢复点不变。')}</p>`,
        tr('Delete local original', '删除本机原件副本'), () => change((deck, copy) => {
          if (state.sharedOriginal !== stored) throw new Error('The workspace changed. Review the shared file again.');
          delete copy.sharedOriginal;
        }));
      offerOriginal(confirm,stored);
      confirm.querySelector('footer [data-action=close]').focus();
    };
  }
  if (point) {
    $('#downloadRecovery').onclick = () => {
      try {
        download('TaskDeck-recovery.json', serializeRecovery(state), 'application/json');
      } catch { error(ui('This recovery point could not be read. Your current workspace was not changed.')); }
    };
    $('#restoreWorkspace').onclick = () => {
      try { confirmWorkspace(previewWorkspaceRestore(state), 'restore'); }
      catch { error(ui('This recovery point could not be read. Your current workspace was not changed.')); }
    };
    $('#discardRecovery').onclick = () => {
      dialog(ui('Delete recovery point?'), `<p>${ui('The previous workspace will be permanently deleted. Current tasks and history will stay.')}</p>`,
        ui('Delete recovery point'), () => change((deck, copy) => discardRecovery(copy)));
    };
  }
  $('#upload').onchange=async e=>{
    const file=e.target.files[0];
    if(!file) return;
    try {
      if(file.size>50*1024*1024) throw new Error('File exceeds 50 MB.');
      const {legacy, replacement} = previewWorkspaceImport(state, await file.text());
      if(!modal.open || !form.isConnected) return;
      confirmWorkspace(replacement, legacy ? 'legacy' : 'archive');
    } catch (err) {
      if(form.isConnected) {
        error(err.message.startsWith('Stop the running') ? err.message : ui('Could not read this TaskDeck backup. Check the format and size (up to 50 MB).'));
        e.target.value='';
      }
    }
  };
}
function confirmClear() {
  if (state.samples.includes(state.deck.activeFocus?.taskID)) {
    toast(tr('Finish sample focus or keep the task before clearing.', '请先结束示例计时，或将任务转为个人任务。'));
    return;
  }
  dialog(ui('Remove sample data?'),`<p>${ui('This removes the built-in tasks, any edits to them, and their focus history. Tasks you created will stay.')}</p>`,ui('Remove samples'),async ()=>{
    const ok = await change((deck,copy)=>{
      copy.deck = withoutSamples(copy);
      removeSampleHistory(copy);
      copy.samples = [];
    });
    if(ok) {clearRecordUndo();navigate('today');}
    return ok;
  });
}
function filterEditor() {
  let views, original;
  try {
    original = localStorage.getItem(viewsKey);
    views = parseSavedViews(original);
  } catch {
    views = null;
  }
  const storeViews = next => withStorageLock(viewsKey, () => {
    const raw = JSON.stringify(next);
    parseSavedViews(raw);
    if (localStorage.getItem(viewsKey) !== original) throw new Error('Views changed elsewhere. Close and reopen Filters.');
    localStorage.setItem(viewsKey, raw);
  }, limitedStorage);
  const scope = saved => {
    const current = saved.direction || ui(labels[saved.view]);
    if (!saved.query) return current;
    return (saved.limitToList ? current : tr('Everywhere','全局')) + ' · ' + ui('Search “{0}”', saved.query);
  };
  const options = (items, value) => Object.entries(items)
    .map(([key, title]) => `<option value="${key}"${key === value ? ' selected' : ''}>${ui(title)}</option>`).join('');
  const current = {view, direction, query:$('#query').value.trim(), sort, limitToList};
  const form = dialog(ui('Filters and saved views'), `
    <p class="viewScope">${esc(scope(current))}</p>
    <div class="pair viewControls">
      <label>${ui('Priority')}<select name="priority" autofocus>${options(priorityFilters, priorityFilter)}</select></label>
      <label>${ui('Date')}<select name="date">${options(dateFilters, dateFilter)}</select></label>
    </div>
    ${views ? `<label>${ui('Save as a view (optional)')}<input name="viewName" placeholder="${ui('View name')}" autocomplete="off"></label>
      <p class="viewScope">${ui('Saved in this browser. Relative dates update each day.')}</p>`
      : `<p>${ui('Saved views unavailable. You can still apply filters.')}</p>`}
    ${views?.length ? `<strong>${ui('Saved views')}</strong>` : ''}
    ${(views ?? []).map((item, i) => `<div class="savedView">
      <button type="button" data-recall="${i}">${esc(item.name)}<small>${esc(scope(item))} · ${ui(priorityFilters[item.priority])} · ${ui(dateFilters[item.date])}</small></button>
      <button type="button" class="small" data-remove="${i}" aria-label="${ui('Remove')} ${esc(item.name)}">${ui('Remove')}</button>
    </div>`).join('')}`, ui('Apply'), async fd => {
    const next = {...current, priority:fd.get('priority'), date:fd.get('date'), name:(fd.get('viewName') || '').trim()};
    if (next.name) {
      try { await storeViews([...views, next]); }
      catch (err) { error(err.message); return false; }
    }
    priorityFilter = next.priority;
    dateFilter = next.date;
    if (priorityFilter === 'all' && dateFilter === 'all') slotMinutes = null;
    renderList();
    if (next.name) toast(ui('View saved.'));
    return true;
  });
  form.elements.viewName?.addEventListener('input', e => {
    form.querySelector('[type=submit]').textContent = e.target.value.trim() ? ui('Save & apply') : ui('Apply');
  });
  for (const control of form.querySelectorAll('[data-recall]')) {
    control.onclick = () => {
      const item = views[Number(control.dataset.recall)];
      ({view, direction, sort, priority:priorityFilter, date:dateFilter} = item);
      limitToList = item.limitToList === true;
      $('#query').value = item.query;
      slotMinutes = null;
      modal.close();
      render();
      resetScroll();
    };
  }
  for (const control of form.querySelectorAll('[data-remove]')) {
    control.onclick = () => {
      const index = Number(control.dataset.remove);
      const item = views[index];
      dialog(ui('Remove saved view?'),`<p class="viewScope">${ui('Remove “{0}”? All tasks will stay.', esc(item.name))}</p>`,
        ui('Remove'), async () => {
          try { await storeViews(views.filter(entry => entry !== item)); }
          catch (err) { error(err.message); return false; }
          filterEditor();
          return false;
        });
    };
  }
}

function drawer(open) {
  $('#shade').hidden=!open;
  $('#sidebar').classList.toggle('show',open);
  if(open) $('#sidebar button').focus();
}
$('#shade').onclick=()=>drawer(false);
document.addEventListener('click',async e=>{
  const el=e.target.closest('[data-action]');
  if(!el) return;
  const id=el.closest('[data-id]')?.dataset.id;
  const action=el.dataset.action;
  if(action!=='menu' && action!=='language') drawer(false);
  switch(action) {
    case 'menu': drawer($('#shade').hidden);break;
    case 'filters': filterEditor();break;
    case 'planner': planner();break;
    case 'projects': openProjects();break;
    case 'daily': openDailyReview();break;
    case 'batch': openBatchEditor();break;
    case 'smart': openSmartPlan();break;
    case 'clearFilters': priorityFilter = dateFilter = 'all';slotMinutes = null;renderList();break;
    case 'nav': navigate(el.dataset.view);break;
    case 'direction': navigate('all',el.dataset.name);break;
    case 'new': editor();break;
    case 'edit': case 'reopenEdit': editor(taskByID(id));break;
    case 'restore': if(await change(deck=>restoreTask(deck,id))) toast(ui('Task restored.'));break;
    case 'toggle': change((deck,copy)=>complete(deck,copy,id));break;
    case 'schedule': {
      const task = taskByID(id), start = dateAt(0);
      const review = repeatMoveReview(state.deck,task,start,calendarIntervals,new Date(),currentFocusEnd());
      if (review.approval) placementEditor({day:dayKey(start),week:false},task,start.toISOString());
      else change(deck=>saveTask(deck,{id,dueAt:start},new Date(),manualContext(null)));
      break;
    }
    case 'skip':
      if (await change(deck => skipOccurrence(deck, id))) {
        const next = taskByID(id);
        toast(ui('Skipped once · Next plan {0} {1}', dayKey(next.dueAt), time(next.dueAt)));
      }
      break;
    case 'budget': budgetEditor();break;
    case 'play': play(id, el.classList.contains('slotMatch') ? slotMinutes : null);break;
    case 'pause': change(deck=>focusPause(deck));break;
    case 'stop': finish();break;
    case 'extendBlock': extendBlockTimer();break;
    case 'jump':
      $('#focus .focusAction')?.focus({preventScroll:true});
      $('#focus').scrollIntoView({block:'center'});
      break;
    case 'timer': timerSettings();break;
    case 'history': focusHistory();break;
    case 'report': report();break;
    case 'data': dataDialog();break;
    case 'language': switchLanguage(tr('zh-Hans', 'en'));break;
    case 'backup': download(locked?'workspace-recovery.json':`TaskDeck-${today}.taskdeck.json`,locked?saved:serializeDeck(withoutSamples(state),state.slotGoal),'application/json');break;
    case 'clear': confirmClear();break;
    case 'close': modal.close();break;
  }
});
$('#query').oninput=()=>{renderNav();renderList();};
$('#globalScope').onclick=()=>{limitToList=false;renderList();};
$('#limitedScope').onclick=()=>{limitToList=true;renderList();};
$('#sort').onchange=e=>{sort=e.target.value;renderList();};
$('#slotToggle').onclick = () => showSlots($('#slotOptions').hidden);
for (const event of ['click', 'focusin']) {
  document.addEventListener(event, e => {
    if (!$('#slotOptions').hidden && !$('#slotPicker').contains(e.target)) showSlots(false);
  });
}
$('#slotPicker').onclick = e => {
  const control = e.target.closest('[data-minutes]');
  if (!control) return;
  const minutes = Number(control.dataset.minutes);
  slotMinutes = slotMinutes === minutes ? null : minutes;
  showSlots(false);
  renderSlots();
  $('#slotToggle').focus({preventScroll:true});
};
$('#focus').onchange=async e=>{
  const input=e.target;
  if(input.id==='choose') {
    if(state.deck.activeFocus) {
      const next=input.value;
      input.value=selected;
      finish(next);
    } else {selected=input.value;renderFocus();}
  } else if(input.hasAttribute('data-step')) {
    const subtasks=structuredClone(taskByID(selected).subtasks);
    subtasks[Number(input.dataset.step)].completedAt=input.checked?new Date():null;
    if(!await change(deck=>saveTask(deck,{id:selected,subtasks}))) input.checked=!input.checked;
  }
};
const quickField = $('#quick input');
let literalTitle = false, composing = false;
let quickReference = new Date(), quickSource = '', quickChoice = 'detected';

// Preview and save resolve missing fields against the same list context.
function quickDraft() {
  const parsed = parseQuickEntry(quickField.value, quickReference);
  const unresolved = unresolvedQuickTime(parsed);
  const values = literalTitle ? {} : correctQuickTime(parsed,quickChoice);
  const task = {
    title: values.title ?? quickField.value.trim(),
    direction: values.direction ?? direction,
    dueAt: values.isInbox || unresolved ? null : values.dueAt ?? targetDay(),
    availableAt: values.availableAt ?? null,
    estimatedMinutes: values.estimatedMinutes ?? 25,
    priority: values.priority ?? 'normal',
    deadlineDay: values.deadlineDay ?? null,
    recurrence: values.recurrence ?? 'none',
    reminderAt: values.reminderAt ?? null,
    reminderEnabled: Boolean(values.reminderAt)
  };
  const schedule = task.dueAt ? tr('Planned ', '计划 ') + dayKey(task.dueAt) + ' ' + time(task.dueAt) : ui('Inbox');
  return {task, schedule, parsed, unresolved, hasTokens: parsed.hasTokens || unresolved};
}

function renderQuickPreview() {
  // A weekly occurrence must not roll forward between preview and Enter.
  quickReference = new Date();
  if (!quickField.value.trim()) literalTitle = false;
  if (quickSource !== quickField.value) {
    quickChoice = 'detected';
    quickSource = quickField.value;
  }
  const {task, schedule, parsed, unresolved, hasTokens} = quickDraft();
  const picker = $('#quickTime');
  picker.hidden = literalTitle || !(parsed.dueAt || parsed.availableAt || parsed.deadlineDay);
  if (!picker.hidden) {
    const choices = [['detected',tr('Detected time','自动识别')]];
    if (!parsed.recurrence && !parsed.reminderAt && !parsed.deadlineDay) {
      choices.push(['earliest',tr('Use as earliest start','设为最早开始')],['plan',tr('Use as planned start','设为计划时间')]);
    }
    if (parsed.reminderAt) choices.push(['noReminder',tr('Remove reminder only','仅移除提醒')]);
    if (parsed.deadlineDay && parsed.dueAt) choices.push(['noDeadline',tr('Remove deadline only','仅移除截止日')]);
    choices.push(['clear',tr('Clear time and use Inbox','清除时间，放入收件箱')]);
    picker.innerHTML = choices.map(([id,label])=>option(id,label,quickChoice)).join('');
  }
  $('#quickHint').hidden = hasTokens;
  $('#quickPreview').hidden = !hasTokens;
  quickField.setAttribute('aria-describedby', hasTokens ? 'quickSummary' : 'quickHint');
  if (!hasTokens) return;
  $('#quickSummary strong').textContent = task.title;
  $('#quickSummary span').textContent = [
    schedule, unresolved && tr('Check time · kept as typed','时间待核对，保留原文'),
    task.availableAt && tr('Earliest start ', '最早可开始 ') + dayKey(task.availableAt) + ' ' + time(task.availableAt),
    minutes(task.estimatedMinutes), task.direction || ui('Uncategorized'), ui(task.priority),
    task.recurrence !== 'none' && ui(task.recurrence[0].toUpperCase() + task.recurrence.slice(1)),
    task.deadlineDay && ui('Deadline') + ' ' + task.deadlineDay,
    task.reminderAt && ui('Reminder') + ' ' + dayKey(task.reminderAt) + ' ' + time(task.reminderAt)
  ].filter(Boolean).join(' · ');
  $('#quickToggle').textContent = literalTitle ? ui('Use detected fields') : ui('Use as typed');
}

$('#quickTime').onchange = event => {
  quickChoice = event.target.value;
  renderQuickPreview();
  quickField.focus({preventScroll:true});
};
$('#quickTemplates').onclick = quickTemplateDialog;
quickField.addEventListener('compositionstart', () => { composing = true; });
quickField.addEventListener('compositionend', () => { composing = false; renderQuickPreview(); });
quickField.onkeydown = event => {
  // Safari can end composition before dispatching its Enter keydown.
  if (event.key === 'Enter' && (composing || event.isComposing || event.keyCode === 229)) event.preventDefault();
};
quickField.oninput = () => { if (!composing) renderQuickPreview(); };
$('#quickToggle').onclick = () => {
  literalTitle = !literalTitle;
  renderQuickPreview();
  quickField.focus({preventScroll: true});
};
$('#quick').onsubmit = async event => {
  event.preventDefault();
  if (composing) return;
  const draft = quickField.value;
  const {task, hasTokens, schedule} = quickDraft();
  if (await change(deck => saveTask(deck, task)) && quickField.value === draft && !composing) {
    if (hasTokens) toast(ui('Task added · {0}', schedule));
    quickField.value = '';
    renderQuickPreview();
  }
};
document.addEventListener('keydown',e=>{
  if(modal.open||e.isComposing||e.ctrlKey||e.altKey||e.metaKey) return;
  if (e.key === 'Escape' && !$('#slotOptions').hidden) {
    showSlots(false);
    $('#slotToggle').focus({preventScroll:true});
    return;
  }
  if (e.key === 'Escape' && slotMinutes && e.target.closest('#slotPicker, #slotResults')) {
    $('#slotToggle').focus({preventScroll:true});
    clearSlots();
    return;
  }
  if(e.key==='Escape') drawer(false);
  if(e.target.matches('input,textarea,select')) return;
  if(e.key==='/') {e.preventDefault();$('#query').focus();}
  if(e.key.toLowerCase()==='n') {e.preventDefault();editor();}
});
function reminderLabel(stamp) {
  return recordLocal(stamp).replace('T', ' ').replace(/:00$/, '');
}
function suspendReminders() {
  remindersSuspended = true;
  reminderCheckpoint = [];
  refreshReminders();
}
function refreshReminders() {
  const {checkpoint, pending} = remindersSuspended ? {checkpoint: [], pending: []}
    : reminderQueue(state.deck, reminderCheckpoint);
  reminderCheckpoint = checkpoint;
  const encoded = JSON.stringify(checkpoint);
  if (encoded !== lastCheckpoint) {
    try {
      if (checkpoint.length) sessionStorage.setItem(reminderKey, encoded);
      else sessionStorage.removeItem(reminderKey);
    } catch { /* In-page delivery still works when tab storage is unavailable. */ }
    lastCheckpoint = encoded;
  }
  if (pending.length === shownReminders.length && pending.every((task, i) => task === shownReminders[i])) return;
  shownReminders = pending;
  $('#reminderBanner').hidden = !pending.length;
  $('#dismissReminders').textContent = pending.length > 1 ? ui('Dismiss all') : ui('Dismiss');
  $('#pendingReminders').innerHTML = pending.map(task => `<li>
    <time>${esc(reminderLabel(effectiveReminderAt(task)))}</time><span>${esc(task.title)}</span>
  </li>`).join('');
}
$('#dismissReminders').onclick = () => {
  // A different reminder may have become due since the last refresh.
  const dismissed = new Set(shownReminders.map(task => task.id));
  reminderCheckpoint = reminderCheckpoint.filter(([id]) => !dismissed.has(id));
  refreshReminders();
};

let lastCheck=Date.now();
function refresh() {
  const now=Date.now();
  if (dayKey() !== today) {
    today = dayKey();
    render();
    if (modal.open && $('#dailyReview')) openDailyReview();
    if (modal.open && $('#weeklyReview')) openWeeklyReview();
  }
  if(state.deck.activeFocus?.runningSince) {
    tick();
    if(Math.floor(lastCheck/15000)!==Math.floor(now/15000)) renderActivity();
  }
  if (now >= nextAvailabilityAt || now < lastCheck) {
    renderList();
    if (!state.deck.activeFocus) renderFocus();
  }
  // Update the affected label in place without disturbing a focused row or draft.
  for (const {label, at} of reminderLabels) {
    const past = at <= now;
    if (label.classList.contains('past') === past) continue;
    label.classList.toggle('past', past);
    label.querySelector('span').textContent = ui(past ? 'Past reminder' : 'Reminder') + ' ' + reminderLabel(label.dataset.reminderAt);
  }
  refreshReminders();
  lastCheck=now;
}
render();
setInterval(refresh,1000);
document.addEventListener('visibilitychange',()=>{if(!document.hidden)refresh();});

function moveScope() {
  return `<label data-move-scope hidden>${tr('Move','改期范围')}
    <select name="moveScope">
      <option value="once">${tr('Only this occurrence','仅这一次')}</option>
      <option value="series">${tr('This and future occurrences','本次及以后')}</option>
    </select></label>`;
}

function repeatSummary(fields) {
  const dates = repeatPreview(fields, true).map(reminderLabel);
  return tr('Next three if completed on plan', '后续三次（假定按时完成）') + ' · ' + dates.join('  ·  ');
}

function currentFocusEnd() {
  return runningGoalEnd(state,clockMode,goal) ?? null;
}

function manualContext(approval) {
  return {busy:calendarIntervals,focusUntil:currentFocusEnd(),approval};
}

function reviewScope() {
  return calendarIntervals.length ? tr('Checked tasks and imported busy times.', '已检查 TaskDeck 任务和导入的忙时。')
    : tr('No imported busy times. Checking TaskDeck only.', '未导入日历忙时，仅检查 TaskDeck。');
}

function overlapLabel(review) {
  return review.details.map(item => {
    if (item.source === 'delivery') return item.project+' · '+reminderLabel(item.deadline)+' · '+tr('Late by ','晚交 ')+minutes(item.minutes);
    if (item.source === 'dependency') return tr('Check project order or schedule the prerequisite first.','请核对项目顺序，或先安排前置任务。');
    const name = item.source === 'focus' ? tr('Running timer','运行中计时')
      : item.source === 'calendar' ? tr('Calendar busy time','日历忙时') : item.title;
    return name + ' · ' + tr('Overlap ', '重叠 ') + minutes(item.minutes);
  }).join(' · ');
}

function editor(t) {
  let reviewed = null;
  const initial = t ? t.dueAt && new Date(t.dueAt) : targetDay();
  const reminderMode = t?.reminderEnabled ? t.reminderAt ? 'custom' : 'plan' : 'off';
  let reminderSeed = t?.reminderAt ? new Date(t.reminderAt) : null;
  function customReminder(value) {
    const local = value?.length === 16 ? value + ':00' : value;
    return reminderSeed && local === recordLocal(reminderSeed) ? reminderSeed : inputInstant(local);
  }
  function availableTime(value) {
    if (!value) return null;
    const local = value.length === 16 ? value + ':00' : value;
    return t?.availableAt && recordLocal(t.availableAt) === local ? t.availableAt : inputInstant(local);
  }
  const localTime = date => `${pad(date.getHours())}:${pad(date.getMinutes())}`;
  const choices = (values, current) => values.map(value =>
    option(value, ui(value[0].toUpperCase() + value.slice(1)), current)).join('');
  const presets = ['Inbox', 'Today', '+1 hour', 'Tomorrow', 'Next Monday'];
  const originalSteps = new Map(t?.subtasks.map(step => [step.id, step]));
  const stepRow = (step = {}) => `<div class="step" data-id="${esc(step.id)}">
    <input type="checkbox" aria-label="${ui('Step completed')}" ${step.completedAt ? 'checked' : ''}>
    <input type="text" aria-label="${ui('Step title')}" placeholder="${ui('Step title')}" required value="${esc(step.title)}">
    <button type="button" class="icon danger" data-remove-step aria-label="${ui('Remove step')}">${icon('close')}</button>
  </div>`;
  const body = `
    ${state.samples.includes(t?.id) ? `<label class="check"><input type="checkbox" name="keepSample" checked> ${tr('Keep task and focus history in personal backups', '转为个人任务，备份时保留任务与专注记录')}</label>` : ''}
    <label>${ui('Title')}<input name="title" autofocus required autocomplete="off" value="${esc(t?.title)}" placeholder="${ui('What needs doing?')}"></label>
    <div class="pair">
      <label>${ui('Direction')}<input name="direction" list="directionOptions" autocomplete="off" value="${esc(t?.direction ?? direction)}" placeholder="${ui('Optional')}"></label>
      <datalist id="directionOptions">${directions().map(name => `<option value="${esc(name)}"></option>`).join('')}</datalist>
      <label>${ui('Estimate (min)')}<input name="estimatedMinutes" type="number" min="1" max="3600" required value="${t?.estimatedMinutes ?? 25}"></label>
    </div>
    ${t && t.id !== state.deck.activeFocus?.taskID ? workLeftField(t) : ''}
    ${t?.plannedBlocks?.length ? `<p class="late">${tr('Editing the start or estimate replaces this block schedule.','更改计划时间或估时会替换当前的分段计划。')}</p>` : ''}
    <div class="planFields">
      <label>${ui('Plan date')}<input type="date" name="day" max="9999-12-31"></label>
      <label>${ui('Plan time')}<input type="time" name="time" required></label>
      <label>${ui('Deadline')}<input type="date" name="deadlineDay" min="1583-01-01" max="9999-12-31" value="${esc(t?.deadlineDay)}"></label>
    </div>
    <details ${t?.availableAt ? 'open' : ''}>
      <summary>${tr('Earliest start','最早可开始')}</summary>
      <label>${tr('Date and time','日期和时间')}
        <input type="datetime-local" step="1" name="availableAt" min="1583-01-01T00:00" max="9999-12-31T23:59:59" value="${t?.availableAt ? esc(recordLocal(t.availableAt)) : ''}">
      </label>
      <button type="button" class="small" data-clear-availability>${tr('Clear earliest start','清除最早开始时间')}</button>
      <p>${tr('Suggestions and automatic plans start here. Manual plans and reminders stay unchanged.', '在此之前不推荐空档或自动排期。手动计划和提醒保持不变。')}</p>
    </details>
    <p class="deadline late" data-deadline-warning role="status"></p>
    <p data-review-scope hidden>${reviewScope()}</p>
    <p class="deadline late" data-overlap-warning role="status"></p>
    <label class="inline" data-confirm-plan hidden><input type="checkbox" name="approvePlan">${tr('Save despite the warnings','仍然保存')}</label>
    <div class="shortcuts">${presets.map(name => `<button type="button" class="small" data-schedule="${name}">${ui(name)}</button>`).join('')}</div>
    <div class="pair">
      <label>${ui('Priority')}<select name="priority">${choices(['normal','important','urgent'],t?.priority)}</select></label>
      <label>${ui('Repeat')}<select name="recurrence">${choices(['none','daily','weekdays','weekly','monthly'],t?.recurrence)}${option('selectedDays',tr('Selected days','指定星期'),repeatMask(t?.recurrence) ? 'selectedDays' : '')}${option('lastWeekday',tr('Last weekday of month','每月最后工作日'),t?.recurrence)}</select></label>
    </div>
    <div class="pair" data-repeat-options hidden>
      <label><span data-interval-label>${ui('Interval')}</span>
        <input type="number" name="recurrenceInterval" min="1" max="99" required value="${t?.recurrenceInterval ?? 1}">
      </label>
      <label>${ui('Repeat from')}<select name="recurrenceFromCompletion">
        <option value="plan">${ui('Plan date')}</option>
        <option value="completion" ${t?.recurrenceFromCompletion ? 'selected' : ''}>${ui('Completion date')}</option>
      </select></label>
    </div>
    <div data-repeat-days hidden>${tr('Mo Tu We Th Fr Sa Su','一 二 三 四 五 六 日').split(' ').map((name,i) => `<label class="inline"><input type="checkbox" name="weekday" value="${1<<i}" ${(repeatMask(t?.recurrence)||31)&(1<<i)?'checked':''}>${name}</label>`).join('')}</div>
    ${moveScope()}
    <p data-repeat-preview aria-live="polite" hidden></p>
    <div class="reminderFields">
      <label>${ui('Reminder')}<select name="reminderMode">
        ${option('off', ui('Off'), reminderMode)}
        ${option('plan', ui('At plan time'), reminderMode)}
        ${option('custom', ui('Custom date & time'), reminderMode)}
      </select></label>
      <label hidden>${ui('Reminder date &amp; time')}<input type="datetime-local" name="reminderAt" step="1" required
        value="${reminderSeed ? recordLocal(reminderSeed) : ''}"></label>
      <p data-reminder-hint hidden>${ui('Reminders appear here while the page is open.')}</p>
      <p class="deadline late" data-reminder-warning role="status"></p>
    </div>
    <label>${ui('Notes')}<textarea name="notes" rows="2" placeholder="${ui('Optional')}">${esc(t?.notes)}</textarea></label>
    <div class="sectionTitle">${ui('Steps')}<button type="button" class="small" data-add-step>${icon('plus')} ${ui('Add step')}</button></div>
    <div data-steps>${(t?.subtasks ?? []).map(stepRow).join('')}</div>`;
  const trash = t ? `<button type="button" class="icon danger" data-trash title="${ui('Move to Trash')}" aria-label="${ui('Move to Trash')}">${icon('trash')}</button>` : '';
  const form = dialog(t ? ui('Edit task') : ui('New task'), body, t ? ui('Save changes') : ui('Create task'), data => change((deck, copy) => {
    const now = new Date();
    const subtasks = [...steps.children].map(row => {
      const previous = originalSteps.get(row.dataset.id);
      return {
        id: previous?.id, title: row.querySelector('[type=text]').value,
        completedAt: row.querySelector('[type=checkbox]').checked ? previous?.completedAt ?? now : null
      };
    });
    const day = data.get('day');
    const clock = data.get('time');
    // Preserve seconds and the original UTC offset when only editing other fields.
    const unchanged = t && initial && day === dayKey(initial) && clock === localTime(initial);
    const dueAt = unchanged ? t.dueAt : day ? new Date(`${day}T${clock}`) : null;
    if (dueAt && !unchanged && (dayKey(dueAt) !== day || localTime(dueAt) !== clock)) {
      throw new Error('Choose a valid local date and time.');
    }
    const remaining = data.get('remainingMinutes');
    if (remaining && (dueAt !== t.dueAt || Number(data.get('estimatedMinutes')) !== t.estimatedMinutes)) {
      throw new Error('Update work left separately from the plan time and total estimate.');
    }
    saveTask(deck, {
      id: t?.id, title: data.get('title'), direction: data.get('direction'), notes: data.get('notes'),
      estimatedMinutes: Number(data.get('estimatedMinutes')), priority: data.get('priority'), dueAt,
      availableAt:availableTime(data.get('availableAt')),
      deadlineDay: data.get('deadlineDay') || null, reminderEnabled: data.get('reminderMode') !== 'off',
      reminderAt: data.get('reminderMode') === 'custom' ? customReminder(data.get('reminderAt')) : null,
      recurrence: data.get('recurrence') === 'selectedDays' ? 'days-' + selectedMask() : data.get('recurrence') ?? 'none', recurrenceInterval: Number(data.get('recurrenceInterval') ?? 1),
      recurrenceFromCompletion: data.get('recurrenceFromCompletion') === 'completion', subtasks,
      onlyThis: data.get('moveScope') !== 'series'
    }, now, manualContext(data.has('approvePlan') ? reviewed : null));
    if (remaining) reviseRemaining(deck,t.id,Number(remaining));
    if (data.has('keepSample')) keepSample(copy, t.id);
  }), trash);
  bindWorkLeft(form);
  const fields = form.elements;
  const steps = form.querySelector('[data-steps]');
  function syncReminder() {
    const mode = fields.reminderMode;
    mode.querySelector('[value="plan"]').disabled = !fields.day.value;
    if (!fields.day.value && mode.value === 'plan') mode.value = 'off';
    const custom = mode.value === 'custom';
    fields.reminderAt.closest('label').hidden = fields.reminderAt.disabled = !custom;
    form.querySelector('[data-reminder-hint]').hidden = mode.value === 'off';
    const warning = form.querySelector('[data-reminder-warning]');
    warning.textContent = '';
    if (mode.value === 'off') return;
    const unchanged = t && initial && fields.day.value === dayKey(initial) && fields.time.value === localTime(initial);
    const plan = unchanged ? initial : fields.day.value && fields.time.value ? new Date(fields.day.value + 'T' + fields.time.value) : null;
    if (custom && !reminderSeed) {
      const now = Date.now();
      const before = plan ? (Math.floor(+plan / 60000) - 15) * 60000 : 0;
      reminderSeed = new Date(before > now ? before : (Math.ceil(now / 60000) + 15) * 60000);
      fields.reminderAt.value = recordLocal(reminderSeed);
    }
    try {
      const instant = custom ? customReminder(fields.reminderAt.value) : plan;
      if (instant && instant <= new Date()) warning.textContent = ui('This time has passed. Saving it will not trigger a new reminder.');
    } catch (e) {
      warning.textContent = ui(e.message);
    }
  }
  const dayBox = form.querySelector('[data-repeat-days]');
  const nextLabel = form.querySelector('[data-repeat-preview]');
  const selectedMask = () => [...dayBox.querySelectorAll('input:checked')].reduce((mask,item)=>mask | Number(item.value),0);
  function syncSchedule() {
    for (const field of [fields.time, fields.recurrence]) field.disabled = !fields.day.value;
    syncReminder();
    const repeat = fields.day.value ? fields.recurrence.value : 'none';
    const unit = {daily: ui('days'), weekly: ui('weeks'), monthly: ui('months')}[repeat];
    form.querySelector('[data-repeat-options]').hidden = repeat === 'none';
    fields.recurrenceFromCompletion.disabled = repeat === 'none';
    fields.recurrenceInterval.disabled = !unit;
    dayBox.hidden = repeat !== 'selectedDays';
    nextLabel.hidden = repeat === 'none';
    const scope = form.querySelector('[data-move-scope]');
    scope.hidden = true;
    fields.recurrence.setCustomValidity(repeat === 'selectedDays' && !selectedMask()
      ? tr('Choose at least one day.', '至少选择一天。') : '');
    if (!nextLabel.hidden) {
      try {
        const rule = {recurrence:repeat === 'selectedDays' ? 'days-'+selectedMask() : repeat,
          recurrenceInterval:unit ? Number(fields.recurrenceInterval.value) : 1,
          recurrenceFromCompletion:fields.recurrenceFromCompletion.value === 'completion'};
        const sameRule = t && Object.keys(rule).every(key => t[key] === rule[key]);
        const unchanged = t && initial && dayKey(initial) === fields.day.value && localTime(initial) === fields.time.value;
        const dueAt = unchanged ? t.dueAt : new Date(fields.day.value+'T'+fields.time.value);
        scope.hidden = !sameRule;
        const move = sameRule ? occurrenceMove(t,dueAt,fields.moveScope.value !== 'series') : {dueAt};
        nextLabel.textContent = repeatSummary({...move,...rule});
      } catch { nextLabel.textContent = fields.recurrence.validationMessage || tr('Check the repeat settings.', '请检查重复设置。'); }
    }
    fields.recurrenceInterval.closest('label').hidden = !unit;
    if (unit) form.querySelector('[data-interval-label]').textContent = ui('Interval ({0})', unit);
    const day = fields.day.value, clock = fields.time.value, estimate = fields.estimatedMinutes.valueAsNumber;
    const unchanged = t && initial && day === dayKey(initial) && clock === localTime(initial);
    const start = unchanged ? t.dueAt : plannerInstant(day,clock);
    const reference = unchanged && estimate === t.estimatedMinutes ? deadlineReference(t)
      : start && fields.estimatedMinutes.validity.valid ? lastOccupiedDay(start,estimate) : null;
    const warning = form.querySelector('[data-deadline-warning]');
    const conflicts = form.querySelector('[data-overlap-warning]');
    conflicts.textContent = '';
    reviewed = null;
    form.querySelector('[data-review-scope]').hidden = !start;
    fields.approvePlan.checked = fields.approvePlan.required = false;
    fields.approvePlan.closest('label').hidden = true;
    try {
      const availableAt = availableTime(fields.availableAt.value);
      const early = start && availableAt && Date.parse(start) < +new Date(availableAt);
      const available = availableAt ? new Date(availableAt).toISOString().replace(/\.\d{3}Z$/, 'Z') : null;
      if (start && !t?.completedAt && fields.estimatedMinutes.validity.valid &&
          (!unchanged || estimate !== t.estimatedMinutes || available !== (t.availableAt ?? null))) {
        const keepBlocks = unchanged && estimate === t.estimatedMinutes && t.plannedBlocks.length;
        const candidate = {...t,estimatedMinutes:keepBlocks ? t.plannedBlocks[0].minutes : estimate,availableAt:available};
        const review = repeatMoveReview(state.deck,candidate,start,calendarIntervals,new Date(),currentFocusEnd());
        conflicts.textContent = [overlapLabel(review),repeatWarnings(review),
          review.alternative && nextOpenLabel(review.alternative)].filter(Boolean).join(' · ');
        reviewed = review.approval;
        fields.approvePlan.closest('label').hidden = !reviewed;
        fields.approvePlan.required = !!reviewed;
      }
      warning.textContent = t?.completedAt ? '' : [deadlineWarning(fields.deadlineDay.value,reference,availableAt),
        early && tr('Manual plan is before the earliest start','手动计划早于最早可开始时间')].filter(Boolean).join(' · ');
    } catch (e) { warning.textContent = ui(e.message); }
  }
  function schedule(date) {
    fields.day.value = date ? dayKey(date) : '';
    fields.time.value = date ? localTime(date) : '09:00';
    syncSchedule();
  }
  schedule(initial);
  fields.day.addEventListener('input', syncSchedule);
  fields.time.addEventListener('input', syncSchedule);
  fields.estimatedMinutes.addEventListener('input', syncSchedule);
  fields.reminderMode.addEventListener('change', syncReminder);
  fields.reminderAt.addEventListener('input', syncReminder);
  fields.deadlineDay.addEventListener('input', syncSchedule);
  fields.availableAt.addEventListener('input', syncSchedule);
  form.querySelector('[data-clear-availability]').onclick = () => { fields.availableAt.value = ''; syncSchedule(); };
  for (const control of [fields.recurrence,fields.recurrenceFromCompletion,fields.recurrenceInterval,fields.time,dayBox,fields.moveScope]) {
    control.addEventListener('change', syncSchedule);
  }
  form.addEventListener('click', event => {
    const control = event.target.closest('[data-schedule], [data-add-step], [data-remove-step]');
    if (!control) return;
    event.stopPropagation();
    if (control.hasAttribute('data-add-step')) {
      steps.insertAdjacentHTML('beforeend', stepRow());
      steps.lastElementChild.querySelector('[type=text]').focus();
    } else if (control.hasAttribute('data-remove-step')) {
      control.closest('.step').remove();
    } else {
      const now = new Date();
      const hour = new Date(now.getTime() + 3600000);
      switch (control.dataset.schedule) {
        case 'Inbox': schedule(null); break;
        case 'Today': schedule(hour < dateAt(1,0) ? hour : dateAt(0,23,59)); break;
        case '+1 hour': schedule(hour); break;
        case 'Tomorrow': schedule(dateAt(1)); break;
        case 'Next Monday': schedule(dateAt((8 - now.getDay()) % 7 || 7)); break;
      }
    }
  });
  if (t) form.querySelector('[data-trash]').onclick = async event => {
    event.stopPropagation();
    if (await change(deck => trashTask(deck, t.id))) {
      if (form.isConnected) modal.close();
      toast(ui('Moved to Trash'));
    }
  };
}

function repeatWarnings(review) {
  return review.hits.map((hit,index) => (hit.tentative ? tr('Possible repeat','可能重复') : tr('Projected repeat','预计重复'))
    + ' · ' + hit.title + ' · ' + dayKey(new Date(hit.from)) + ' ' + time(new Date(hit.from)) + ' · ' + minutes(review.repeatMinutes[index])).join(' · ');
}

function nextOpenLabel(start) {
  return tr('Next open time','下个空档') + ' · ' + time(start);
}

function budgetEditor() {
  const target = dateAt(1);
  let proposal = [];
  const { planned } = budget(state.deck);
  const open = tasksFor(state.deck, 'today').filter(t => !t.completedAt && !t.scheduleLocked && !t.plannedBlocks.length);
  const body = `
    <label>${ui('Daily budget (min)')}<input type="number" name="budget" min="15" max="1440" step="15" required value="${state.deck.budgetMinutes}"></label>
    <p aria-live="polite" data-summary></p>
    <button type="button" class="secondary" id="replanSmart">${tr('Smart schedule','智能排期')}</button>
    <p>${reviewScope()}</p>
    <p class="deadline late" data-move-warning role="status"></p>
    <label class="inline" data-approve hidden><input type="checkbox" name="approve">${ui('Move despite the warnings')}</label>
    <div data-replan hidden>
      <div class="sectionTitle">${ui('Move to tomorrow at 9 AM')}</div>
      ${open.map(t => `<label class="inline"><input type="checkbox" name="move" value="${esc(t.id)}">${esc(t.title)} · ${minutes(t.estimatedMinutes)}</label>`).join('')}
    </div>`;
  const form = dialog(ui('Daily budget'), body, ui('Save plan'), data => change(deck => {
    deck.budgetMinutes = Number(data.get('budget'));
    if (dayKey(dateAt(1)) !== dayKey(target)) throw new Error('The day changed. Reopen the daily budget.');
    for (const {task, conflicts, repeats} of proposal) {
      movePlan(deck,task,target,conflicts,repeats.firm,new Date(),true,manualContext(repeats.approval));
    }
  }));
  $('#replanSmart').onclick = () => {
    const data = new FormData(form);
    if (Number(data.get('budget')) !== state.deck.budgetMinutes) return error(tr('Save your budget first.', '请先保存预算。'));
    openSmartPlan(data.getAll('move'));
  };
  function preview() {
    const limit = form.elements.budget.valueAsNumber;
    const selected = new Set(new FormData(form).getAll('move'));
    const moved = open.reduce((total, t) => total + (selected.has(t.id) ? t.estimatedMinutes : 0), 0);
    const remaining = limit - planned + moved;
    const warnings = [];
    const save = form.querySelector('[type=submit]');
    save.disabled = false;
    try {
      proposal = previewBudgetMoves(state.deck, selected, target, calendarIntervals, new Date(), currentFocusEnd());
      for (const {task, repeats, late} of proposal) {
        if (repeats.hits.length) warnings.push(task.title + ' · ' + repeatWarnings(repeats));
        if (repeats.alternative) warnings.push(nextOpenLabel(repeats.alternative));
        if (isWaiting(task,target)) warnings.push(tr('Plan is before the earliest start','计划早于最早可开始时间') + ' · ' + task.title);
        if (late) warnings.push(ui('Planned after deadline') + ' · ' + task.title);
        if (repeats.details.length) warnings.push(task.title + ' · ' + overlapLabel(repeats));
      }
    } catch (e) {
      warnings.push(ui(e.message));
      save.disabled = true;
    }
    form.querySelector('[data-move-warning]').textContent = warnings.join(' · ');
    const confirm = proposal.some(p=>p.late || p.repeats.approval);
    form.querySelector('[data-approve]').hidden = !confirm || save.disabled;
    form.elements.approve.required = confirm && !save.disabled;
    form.elements.approve.checked = false;
    form.querySelector('[data-replan]').hidden = !open.length || (planned <= limit && !selected.size);
    form.querySelector('[data-summary]').textContent = Number.isFinite(limit)
      ? `${ui('{0} planned today', minutes(planned - moved))} · ${minutes(Math.abs(remaining))} ${remaining < 0 ? ui('over budget') : ui('left')}`
      : `${ui('{0} planned today', minutes(planned - moved))}`;
  }
  form.addEventListener('input', event => { if (event.target.name !== 'approve') preview(); });
  preview();
}

function reviewLine({originalMinutes, actualSeconds, deltaSeconds, deltaPercent}) {
  const original = ui('Original {0}', minutes(originalMinutes));
  if (actualSeconds === null) return `${original} · ${ui('Untracked')}`;
  const sign = n => n > 0 ? '+' : n < 0 ? '−' : '';
  const delta = sign(deltaSeconds) + exact(Math.abs(deltaSeconds));
  const percent = sign(deltaPercent) + Math.abs(deltaPercent) + '%';
  return `${original} · ${ui('Lifetime focus {0}', exact(actualSeconds))} · ${delta} (${percent})`;
}

const pixelsPerHour = 72;
const plannerY = ms => ms * pixelsPerHour / 3600000;
const plannerTime = value => reminderLabel(new Date(value)).slice(11);
const plannerStamp = value => reminderLabel(new Date(value));

function repeatedDay(value) {
  const bounds = plannerBounds(dayKey(value));
  return bounds && bounds.end - bounds.start > 86400000;
}

function plannerZone(date) {
  const offset = -date.getTimezoneOffset();
  return ` UTC${offset < 0 ? '−' : '+'}${pad(Math.floor(Math.abs(offset) / 60))}:${pad(Math.abs(offset) % 60)}`;
}

function planRange(task, start = task.dueAt) {
  if (start === task.dueAt && task.plannedBlocks?.length) {
    return scheduleParts(task).map(p => planRange({...task,plannedBlocks:[],estimatedMinutes:p.minutes},p.startAt)).join(' · ');
  }
  if (!start) return ui('Inbox');
  const from = new Date(start), to = new Date(+from + task.estimatedMinutes * 60000);
  const changed = from.getTimezoneOffset() !== to.getTimezoneOffset() || repeatedDay(from) || repeatedDay(to);
  const zone = stamp => changed ? plannerZone(stamp) : '';
  return plannerStamp(from) + zone(from) + ' – ' + (dayKey(from) === dayKey(to) ? plannerTime(to) : plannerStamp(to)) + zone(to);
}

function plannerStep(day, step) {
  for (let offset = step; Math.abs(offset) <= Math.abs(step) + 1; offset += Math.sign(step)) {
    const next = new Date(Date.parse(day) + offset * 86400000).toISOString().slice(0, 10);
    if (plannerBounds(next)) return next;
  }
  return null;
}

function plannerBlock(block, bounds) {
  const {task, start, end, column, columnCount, hasConflicts} = block;
  const continuation = !scheduleParts(task).some(p => p.startAt === start);
  const fixed = continuation || task.scheduleLocked || task.plannedBlocks?.length;
  const blockLength = Math.round((Date.parse(end)-Date.parse(start))/60000);
  const height = plannerY(Date.parse(end) - Date.parse(start));
  const left = 100 * column / columnCount;
  const title = [task.title, planRange({...task,dueAt:start,plannedBlocks:[],estimatedMinutes:blockLength}), minutes(blockLength),
    hasConflicts && ui('Overlaps another task'),
    continuation && ui('Continues from an earlier day')].filter(Boolean).join(' · ');
  const style = `top:${plannerY(Date.parse(start) - bounds.start)}px;height:${Math.max(height, 2)}px;left:${left}%;width:${100 / columnCount}%;--tone:${color(task.direction)}`;
  return `<button type="button" class="plannerBlock${height < 38 ? ' compact' : ''}${height < 16 ? ' tiny' : ''}${hasConflicts ? ' clash' : ''}"
    data-plan-task="${task.id}" data-plan-stamp="${start}" ${fixed ? 'data-continued' : ''} style="${style}" title="${esc(title)}" aria-label="${esc(title)}">
    <span class="plannerInfo">
      <strong>${hasConflicts ? '! ' : ''}${continuation ? '↳ ' : ''}${esc(task.title)}</strong>
      <span>${continuation ? ui('Continued') : plannerTime(start)} · ${minutes(blockLength)}</span>
      ${height >= 60 ? `<small>${esc(task.direction || ui('Uncategorized'))}${hasConflicts ? ' · ' + ui('Conflict') : ''}</small>` : ''}
    </span>
    ${fixed || height < 40 ? '' : `<i class="plannerGrip" aria-hidden="true"></i>`}
  </button>`;
}

// A few pixels cannot distinguish dozens of simultaneous targets. Collapse
// only those connected groups and keep every item selectable in the agenda.
function plannerLane(blocks, bounds) {
  const html = [];
  for (let i = 0; i < blocks.length;) {
    const first = blocks[i++];
    if (first.columnCount <= 24) {
      html.push(plannerBlock(first, bounds));
      continue;
    }
    const start = Date.parse(first.start);
    let end = Date.parse(first.end), count = 1;
    while (i < blocks.length && Date.parse(blocks[i].start) < end) {
      end = Math.max(end, Date.parse(blocks[i++].end));
      count++;
    }
    const style = `top:${plannerY(start - bounds.start)}px;height:${Math.max(3, plannerY(end - start))}px`;
    html.push(`<button type="button" class="plannerCluster" style="${style}" data-show-group="${first.task.id}"
      aria-label="${ui('Show {0} overlapping tasks in the list', count)}">${ui('{0} overlaps · See list', count)}</button>`);
  }
  return html.join('');
}

function plannerItem(task, conflict = false) {
  return `<button class="plannerItem" type="button" style="--tone:${color(task.direction)}" data-plan-task="${task.id}">
    <strong>${esc(task.title)}</strong>
    ${task.dueAt ? `<span>${esc(planRange(task))}</span>` : ''}
    <span>${minutes(task.estimatedMinutes)} · ${esc(task.direction || ui('Uncategorized'))}</span>
    ${conflict ? `<b>${ui('Conflict')}</b>` : ''}
  </button>`;
}

function renderPlannerRail(rail, entries, inbox, context) {
  const size = 40;
  const prefs = context.rail ??= {query: '', pages: [0, 0]};
  const groups = [
    {title: ui('On the plan'), items: entries, empty: ui('No tasks planned for these dates.')},
    {title: ui('Inbox'), items: inbox.map(task => ({task})), empty: ui('No unscheduled tasks.')}
  ];
  rail.innerHTML = `${groups.some(group => group.items.length > size) ?
    `<input type="search" aria-label="${ui('Find a planner task')}" value="${esc(prefs.query)}" placeholder="${ui('Find a task')}">` : ''}
    <div class="plannerSections"></div>`;
  const search = rail.querySelector('input'), sections = rail.querySelector('.plannerSections');
  function update() {
    const query = prefs.query.toLowerCase().trim();
    sections.innerHTML = groups.map(({title, items, empty}, index) => {
      if (query) items = items.filter(({task}) => [task.title, task.direction].some(s => s.toLowerCase().includes(query)));
      const page = prefs.pages[index] = Math.min(prefs.pages[index], Math.max(0, Math.ceil(items.length / size) - 1));
      const from = page * size, to = Math.min(from + size, items.length);
      return `<section>
        <h3>${title} <span class="badge">${items.length}</span></h3>
        ${items.length > size ? `<div class="plannerPages">
          <button class="small" type="button" data-page="${index}" data-step="-1" ${page ? '' : 'disabled'}>${ui('Prev')}</button>
          <span>${from + 1}–${to}</span>
          <button class="small" type="button" data-page="${index}" data-step="1" ${to < items.length ? '' : 'disabled'}>${ui('Next')}</button>
        </div>` : ''}
        ${items.slice(from, to).map(({task, conflict}) => plannerItem(task, conflict)).join('') ||
          `<p>${query ? ui('No matches.') : empty}</p>`}
      </section>`;
    }).join('');
  }
  if (search) search.oninput = () => {
    prefs.query = search.value;
    prefs.pages.fill(0);
    update();
  };
  rail.onclick = event => {
    const button = event.target.closest('[data-page]');
    if (!button) return;
    const index = Number(button.dataset.page);
    prefs.pages[index] += Number(button.dataset.step);
    update();
    sections.children[index].querySelector('.plannerItem')?.focus();
  };
  update();
  return id => {
    const index = entries.findIndex(({task}) => task.id === id);
    if (index < 0) return;
    if (search) search.value = prefs.query = '';
    prefs.pages[0] = Math.floor(index / size);
    update();
    rail.querySelector(`[data-plan-task="${id}"]`)?.focus();
  };
}

// Busy times are scoped to this page, never to the portable deck or preferences.

function calendarPanel(context) {
  const days = plannerDays(context.day,context.week);
  const bounds = {start:plannerBounds(days[0]).start, end:plannerBounds(days.at(-1)).end};
  const form = dialog(tr('Calendar availability','日历忙时'), `
    <p>${tr('Import a local .ics to avoid busy times in Smart schedule. Only anonymous times remain in this tab until you reload or clear them.',
            '导入本地 .ics 后，智能排期会避开忙时。仅在当前页面保留匿名时段，刷新或清除后即移除。')}</p>
    <label>${tr('iCalendar file · up to 2 MB','日历文件 · 最大 2 MB')}<input type="file" accept=".ics,text/calendar" id="calendarUpload"></label>
    <p id="calendarPreview" role="status"></p>
    <button type="button" class="primary" id="useCalendar" disabled>${tr('Replace busy times','替换忙时')}</button>
    <button type="button" class="secondary" id="clearCalendar" ${calendarIntervals.length ? '' : 'disabled'}>${tr('Clear busy times','清除忙时')} · ${calendarIntervals.length}</button>
    <div class="sectionTitle">${tr('Export open task blocks','导出待办时段')}</div>
    <p>${days[0]} – ${days.at(-1)} · ${tr('Includes complete overnight blocks. No external events.','跨天时段完整导出，不含外部事件。')}</p>
    <label class="inline"><input type="checkbox" name="calendarTitles">${tr('Include task titles','包含任务标题')}</label>
    <button type="button" class="secondary" id="exportCalendar">${tr('Export plan as .ics','导出计划为 .ics')}</button>
    <button type="button" class="secondary" id="calendarBack">${tr('Back to Planner','返回日程')}</button>`);
  const upload = $('#calendarUpload'), preview = $('#calendarPreview'), use = $('#useCalendar');
  let pending, read = 0;
  upload.onchange = async () => {
    const sequence = ++read;
    const file = upload.files[0];
    use.disabled = true;
    pending = null;
    preview.textContent = '';
    if (!file) return;
    try {
      if (file.size > calendarFileLimit) throw new Error('Choose an iCalendar file up to 2 MB.');
      const source = await file.text();
      if (sequence !== read || !form.isConnected) return;
      const {busy,skipped} = parseCalendar(source);
      pending = busy;
      const range = busy.length ? ' · '+dayKey(busy[0].startAt)+' – '+dayKey(busy.at(-1).endAt) : '';
      preview.textContent = busy.length + tr(busy.length === 1 ? ' busy interval' : ' busy intervals',' 个忙时段') + range +
        (skipped ? ' · '+skipped+tr(' unsupported events or series skipped. Review your calendar before applying.',
                                    ' 条无法识别的事件或重复系列已跳过，应用前请核对日历。') : '');
      preview.classList.toggle('late',skipped > 0);
      use.disabled = !busy.length;
    } catch (e) { if (sequence === read) preview.textContent = ui(e.message); }
    finally { if (sequence === read) upload.value = ''; }
  };
  use.onclick = () => {
    if (!pending?.length) return;
    calendarIntervals = pending;
    planner(context);
  };
  $('#clearCalendar').onclick = () => { calendarIntervals = []; planner(context); };
  $('#calendarBack').onclick = () => planner(context);
  $('#exportCalendar').onclick = () => {
    const text = exportCalendar(state.deck,bounds,form.elements.calendarTitles.checked);
    if (!text) return error(tr('No blocks to export in this view.','当前视图没有可导出的时段。'));
    download('TaskDeck-'+days[0]+'.ics',text,'text/calendar;charset=utf-8');
  };
}

function repeatsLayer(bounds) {
  const holds = repeatReservations(state.deck.tasks, bounds);
  return holds.map(h => {
    const from = Math.max(h.from,bounds.start), to = Math.min(h.to,bounds.end);
    const top = plannerY(from - bounds.start), height = Math.max(3,plannerY(to - from));
    const label = (h.tentative ? tr('Estimate','预估') : tr('Repeat','重复'))+' · '+plannerTime(from)+' '+h.title;
    const group = holds.filter(p=>p.from<h.to && p.to>h.from);
    const width = 100 / group.length, left = group.indexOf(h)*width;
    return `<div class="plannerRepeat" style="top:${top}px;height:${height}px;left:${left}%;width:${width}%" aria-label="${esc(label)}">${esc(label)}</div>`;
  }).join('');
}

function busyLayer(bounds) {
  return calendarBusy(calendarIntervals,bounds).map(({startAt,endAt}) => {
    const top = plannerY(Date.parse(startAt) - bounds.start);
    const height = Math.max(2,plannerY(Date.parse(endAt) - Date.parse(startAt)));
    const label = tr('Busy','忙碌')+' · '+plannerTime(startAt)+' – '+plannerTime(endAt);
    return `<div class="plannerBusy" style="top:${top}px;height:${height}px" aria-label="${esc(label)}">${esc(label)}</div>`;
  }).join('');
}

function planner(context = {day: view === 'tomorrow' ? dayKey(dateAt(1)) : dayKey(), week: false}) {
  const form = dialog(ui('Planner'), `
    <div id="plannerBar">
      <div class="plannerMode" role="group" aria-label="${ui('Planner view')}">
        <button type="button" data-mode="day">${ui('Day')}</button><button type="button" data-mode="week">${ui('Week')}</button>
      </div>
      <div class="plannerNav">
        <button type="button" id="previousDate" aria-label="${ui('Previous period')}" class="icon">${icon('arrow')}</button>
        <button type="button" id="plannerToday" class="small">${ui('Today')}</button>
        <button type="button" id="nextDate" aria-label="${ui('Next period')}" class="icon">${icon('arrow')}</button>
      </div>
      <input id="plannerDate" type="date" aria-label="${ui('Planner date')}" min="1583-01-01" max="9999-12-31" required>
      <button type="button" class="secondary" data-action="smart">${tr('Smart schedule','智能排期')}</button>
      <button type="button" class="secondary" data-action="projects">${icon('projects')}${tr('Projects','项目')}</button>
      <button type="button" class="secondary" id="availability">${tr('Calendar','日历')}${calendarIntervals.length ? ' · '+calendarIntervals.length : ''}</button>
      <p id="plannerCount" role="status"></p>
    </div>
    <div id="plannerContent">
      <div id="timeline" tabindex="0" role="region" aria-label="${ui('Local time grid')}" aria-describedby="plannerHint"></div>
      <aside id="plannerRail" aria-label="${ui('Tasks to schedule')}"></aside>
    </div>
    <div id="plannerFoot">
      <p id="plannerHint">${ui('All directions · Local time · Drag a block to snap to 15 minutes or select any task to set a time.')}</p>
      <p id="plannerStatus" role="status"></p>
    </div>`);
  const timeline = $('#timeline'), rail = $('#plannerRail'), input = $('#plannerDate');
  const status = $('#plannerStatus');
  $('#availability').onclick = () => calendarPanel(context);
  const previous = $('#previousDate'), next = $('#nextDate');
  let showGroup;
  const open = (taskID, stamp) => {
    const task = taskByID(taskID);
    if (!task || task.completedAt || task.deletedAt) return;
    context.scroll = [timeline.scrollLeft, timeline.scrollTop, rail.scrollTop];
    placementEditor(context, structuredClone(task), null, stamp);
  };
  function paint() {
    const days = plannerDays(context.day, context.week);
    const today = dayKey(), now = Date.now();
    input.value = context.day;
    for (const mode of form.querySelectorAll('[data-mode]')) {
      mode.setAttribute('aria-pressed', String(context.week === (mode.dataset.mode === 'week')));
    }
    const step = context.week ? 7 : 1;
    previous.disabled = !plannerStep(context.day, -step);
    next.disabled = !plannerStep(context.day, step);
    const agenda = new Map();
    const columns = days.map(day => {
      const bounds = plannerBounds(day);
      const blocks = planBlocks(state.deck, day);
      for (const block of blocks) {
        if (!agenda.has(block.task.id)) agenda.set(block.task.id, {task: block.task, conflict: false});
        if (block.hasConflicts) agenda.get(block.task.id).conflict = true;
      }
      return {day, bounds, blocks, hours: (bounds.end - bounds.start) / 3600000};
    });
    const hours = Math.max(...columns.map(column => column.hours));
    const ticks = Array.from({length: Math.ceil(hours)}, (_, i) => i);
    const header = columns.map(({day, bounds, hours}) => `
      <button type="button" class="plannerDayHead${day === today ? ' today' : ''}" data-planner-day="${day}"
        aria-label="${ui('Show {0}', day)}" ${day === context.day ? 'aria-current="date"' : ''}>
        <span>${fmt(bounds.start, {weekday: 'short'})}</span>
        <strong>${fmt(bounds.start, {day: 'numeric', month: 'short'})}</strong>
        ${hours === 24 ? '' : `<small>${+hours.toFixed(2)}${tr('h', '时')}</small>`}
      </button>`).join('');
    // A repeated or skipped local hour is drawn by actual elapsed time. In a
    // week with a clock change, annotate the affected column with local times.
    const stamps = ticks.map(i => `<span style="top:${i * pixelsPerHour}px">${columns.length === 1
      ? plannerTime(columns[0].bounds.start + i * 3600000) : pad(i) + ':00'}</span>`).join('');
    const lanes = columns.map(({day, bounds, blocks, hours}) => {
      const adjusted = columns.length === 1 || hours === 24 ? '' : ticks.filter(i => i < hours)
        .map(i => `<small style="top:${i * pixelsPerHour}px">${plannerTime(bounds.start + i * 3600000)}</small>`).join('');
      const line = day === today ? `<div class="plannerNow" style="top:${plannerY(now - bounds.start)}px"></div>` : '';
      return `<div class="plannerDay${day === today ? ' today' : ''}" data-lane="${day}" style="height:${hours * pixelsPerHour}px">
        ${adjusted}${busyLayer(bounds)}${repeatsLayer(bounds)}${plannerLane(blocks, bounds)}${line}
      </div>`;
    }).join('');
    timeline.innerHTML = `<div class="plannerCanvas" style="--days:${days.length};--hour:${pixelsPerHour}px;--grid-width:${days.length > 1 ? days.length * 115 + 52 : 0}px">
      <div class="plannerHeaders"><div>${ui('Local')}</div>${header}</div>
      <div class="plannerLanes"><div class="plannerHours">${stamps}</div>${lanes}</div>
    </div>`;
    const entries = [...agenda.values()];
    const conflicts = entries.filter(({conflict}) => conflict).length;
    const inbox = tasksFor(state.deck, 'inbox');
    $('#plannerCount').textContent = ui('{0} planned · {1} with conflicts', entries.length, conflicts);
    showGroup = renderPlannerRail(rail, entries, inbox, context);
    status.textContent = context.message || '';
    delete context.message;
    const landing = timeline.querySelector(`.plannerBlock[data-plan-task="${context.landing || ''}"]`);
    const starts = columns.flatMap(({bounds, blocks}) => blocks.filter(b => scheduleParts(b.task).some(p => p.startAt === b.start))
      .map(b => plannerY(Date.parse(b.start) - bounds.start)));
    const reference = timeline.querySelector(`[data-lane="${context.day}"]`);
    // A continuation always begins at the top of the visible day.
    const fallback = entries.length ? 0 : 9 * pixelsPerHour;
    const top = landing ? landing.offsetTop : starts.length ? starts.reduce((a, b) => Math.min(a, b)) : fallback;
    timeline.scrollTop = context.scroll?.[1] ?? Math.max(0, top - pixelsPerHour);
    timeline.scrollLeft = context.scroll?.[0] ?? Math.max(0, reference.offsetLeft - timeline.clientWidth / 2 + reference.offsetWidth / 2);
    rail.scrollTop = context.scroll?.[2] ?? 0;
    delete context.scroll;
    delete context.landing;
  }
  function visit(day, week = context.week) {
    if (!plannerBounds(day)) {
      status.textContent = ui('Choose a valid local date.');
      return;
    }
    context.day = day;
    context.week = week;
    delete context.rail;
    paint();
  }
  form.addEventListener('click', event => {
    const button = event.target.closest('button');
    if (!button) return;
    if (button.dataset.planTask) open(button.dataset.planTask,button.dataset.planStamp);
    else if (button.dataset.showGroup) showGroup(button.dataset.showGroup);
    else if (button.dataset.mode) visit(context.day, button.dataset.mode === 'week');
    else if (button.dataset.plannerDay) visit(button.dataset.plannerDay, false);
    else if (button.id === 'plannerToday') visit(dayKey());
    else if (button === previous || button === next) {
      visit(plannerStep(context.day, (context.week ? 7 : 1) * (button === previous ? -1 : 1)));
    }
  });
  input.onchange = () => visit(input.value);
  paint();
  enablePlanDrag(timeline, status, (taskID, stamp) => {
    context.scroll = [timeline.scrollLeft, timeline.scrollTop, rail.scrollTop];
    placementEditor(context, structuredClone(taskByID(taskID)), stamp);
  });
}

function enablePlanDrag(timeline, status, preview) {
  let drag = null, frame = 0, suppressClick = false;
  const ghost = document.createElement('div');
  ghost.className = 'plannerGhost';
  ghost.setAttribute('aria-hidden', 'true');

  function position() {
    const {x, y, offset, task} = drag;
    const grid = timeline.getBoundingClientRect();
    const top = timeline.querySelector('.plannerHeaders').getBoundingClientRect().bottom;
    const left = timeline.querySelector('.plannerHours').getBoundingClientRect().right;
    drag.stamp = null;
    if (x < left || x >= grid.right || y < top || y >= grid.bottom) {
      ghost.remove();
      status.textContent = ui('Drop inside the calendar or press Escape to cancel.');
      return;
    }
    const lane = [...timeline.querySelectorAll('[data-lane]')].find(column => {
      const rect = column.getBoundingClientRect();
      return x >= rect.left && x < rect.right;
    });
    if (!lane) return;
    const {start, end} = plannerBounds(lane.dataset.lane);
    const raw = (y - lane.getBoundingClientRect().top - offset) / pixelsPerHour * 60;
    const elapsed = Math.max(0, Math.min((end - start) / 60000 - 15, Math.round(raw / 15) * 15));
    const local = new Date(start + elapsed * 60000);
    const stamp = plannerSlot(lane.dataset.lane, local.getHours() * 60 + local.getMinutes());
    if (!stamp || !plannerFits(task, stamp)) {
      status.textContent = ui('Choose another start time.');
      ghost.remove();
      return;
    }
    drag.stamp = stamp;
    const height = plannerY(Math.min(end - Date.parse(stamp), task.estimatedMinutes * 60000));
    ghost.style.top = plannerY(Date.parse(stamp) - start) + 'px';
    ghost.style.height = Math.max(3, height) + 'px';
    if (ghost.parentNode !== lane) lane.append(ghost);
    status.textContent = planRange(task, stamp) + ' · ' + ui('Release to review');
  }

  function scroll() {
    if (!drag?.moving || !timeline.isConnected) return;
    const rect = timeline.getBoundingClientRect();
    const {x, y} = drag;
    if (x >= rect.left && x < rect.right && y >= rect.top && y < rect.bottom) {
      const dx = x < rect.left + 78 ? -7 : x > rect.right - 28 ? 7 : 0;
      const dy = y < rect.top + 76 ? -7 : y > rect.bottom - 28 ? 7 : 0;
      if (dx || dy) {
        timeline.scrollBy(dx, dy);
        position();
      }
    }
    frame = requestAnimationFrame(scroll);
  }

  function finish(commit) {
    if (!drag) return;
    const {block, pointerId, moving, stamp, task} = drag;
    drag = null;
    cancelAnimationFrame(frame);
    ghost.remove();
    block.classList.remove('moving');
    if (block.hasPointerCapture(pointerId)) block.releasePointerCapture(pointerId);
    if (!moving) return;
    suppressClick = true;
    setTimeout(() => { suppressClick = false; }, 0);
    status.textContent = '';
    if (commit && stamp) preview(task.id, stamp);
  }
  timeline.addEventListener('pointerdown', event => {
    const block = event.target.closest('.plannerBlock:not([data-continued])');
    if (!block || drag || event.button !== 0 || !event.isPrimary) return;
    // On touch devices keep the block scrollable except for its drag handle.
    if (event.pointerType === 'touch' && !event.target.closest('.plannerGrip')) return;
    const {clientX: x, clientY: y, pointerId} = event;
    drag = {block, pointerId, task: taskByID(block.dataset.planTask), x, y, offset: y - block.getBoundingClientRect().top};
    block.setPointerCapture(pointerId);
  });
  timeline.addEventListener('pointermove', event => {
    if (drag?.pointerId !== event.pointerId) return;
    if (!drag.moving) {
      if (Math.hypot(event.clientX - drag.x, event.clientY - drag.y) < 5) return;
      drag.moving = true;
      drag.block.classList.add('moving');
      frame = requestAnimationFrame(scroll);
    }
    drag.x = event.clientX;
    drag.y = event.clientY;
    position();
  });
  timeline.addEventListener('pointerup', event => {
    if (drag?.pointerId !== event.pointerId) return;
    if (drag.moving || Math.hypot(event.clientX - drag.x, event.clientY - drag.y) >= 5) {
      drag.moving = true;
      drag.x = event.clientX;
      drag.y = event.clientY;
      position();
    }
    finish(true);
  });
  for (const type of ['pointercancel', 'lostpointercapture']) {
    timeline.addEventListener(type, e => { if (drag?.pointerId === e.pointerId) finish(false); });
  }
  timeline.addEventListener('keydown', event => {
    if (event.key === 'Escape' && drag) { event.preventDefault(); finish(false); }
  });
  timeline.addEventListener('click', event => {
    if (suppressClick) { event.preventDefault(); event.stopPropagation(); }
  }, true);
}

function blockControls(task, stamp) {
  const parts = scheduleParts(task);
  if (!parts.length) return '';
  const labels = parts.map((part,index) => {
    const seconds = interruptedSeconds(state, task.id, part);
    const selected = Date.parse(part.startAt) <= Date.parse(stamp)
      && Date.parse(stamp) < Date.parse(part.startAt) + part.minutes * 60000;
    const action = seconds ? tr('Resume block','继续这一段') : tr('Focus this block','专注这一段');
    const range = planRange({...task,plannedBlocks:[],estimatedMinutes:part.minutes},part.startAt);
    return `<div class="blockChoice">${parts.length > 1 ? '<span>'+esc(range)+'</span>' : ''}
      <button type="button" data-block-index="${index}" class="${selected?'primary':'secondary'}" ${state.deck.activeFocus?'disabled':''}>
        ${icon('play')}${action} · ${index+1}/${parts.length} · ${seconds ? exact(seconds) : minutes(part.minutes)}
      </button></div>`;
  });
  if (state.deck.activeFocus) labels.unshift('<p>'+ui('Finish the current timer before starting a block.')+'</p>');
  return labels.join('');
}

function wireBlockControls(form, task) {
  for (const button of form.querySelectorAll('[data-block-index]')) {
    button.onclick = async () => {
      if (form.inert) return;
      form.inert = true;
      try {
        const started = await change((deck,copy) => startBlockFocus(copy, task, Number(button.dataset.blockIndex)));
        if (started && form.isConnected) {
          modal.close();
          focusDock.reveal();
        }
      } finally { form.inert = false; }
    };
  }
}

function placementEditor(context, task, dropped, stamp) {
  if (task.scheduleLocked || task.plannedBlocks?.length) {
    const form = dialog(tr('Scheduled blocks','计划时段'), `<strong>${esc(task.title)}</strong>
      ${scheduleParts(task).length === 1 ? '<p>'+esc(planRange(task))+'</p>' : ''}
      ${blockControls(task, stamp)}
      <p>${ui('Use Smart schedule to unlock or reschedule blocks.')}</p>
      <button type="button" class="primary" data-open-smart>${tr('Smart schedule','智能排期')}</button>`);
    wireBlockControls(form,task);
    form.querySelector('[data-open-smart]').onclick = () => openSmartPlan(task.scheduleLocked ? [] : [task.id]);
    return;
  }
  const suggested = plannerSuggestion(context.day);
  const initial = dropped || task.dueAt || (task.availableAt && (!suggested || task.availableAt > suggested) ? task.availableAt : suggested);
  const clock = initial ? plannerTime(initial) : '09:00';
  const day = initial ? dayKey(initial) : context.day;
  let approved;
  const form = dialog(task.dueAt ? ui('Move task') : ui('Schedule task'), `
    <div class="recordSummary"><div><strong>${esc(task.title)}</strong><b>${minutes(task.estimatedMinutes)}</b></div>
      <p>${esc(task.direction || ui('Uncategorized'))} · ${esc(planRange(task))}</p>
    </div>
    ${dropped ? '' : blockControls(task,stamp)}
    <div id="placementFields" class="pair">
      <label>${ui('Plan date')}<input type="date" name="planDay" required value="${day}" min="1583-01-01" max="9999-12-31" autofocus></label>
      <label>${ui('Start time')}<input type="time" name="planTime" step="1" required value="${clock}"></label>
    </div>
    ${moveScope()}
    <p data-next-dates hidden></p>
    <div id="placementPreview" role="status"></div>
    ${task.reminderAt ? `<p>${ui('Custom reminder stays at {0}.', esc(reminderLabel(task.reminderAt)))}</p>` :
      task.reminderEnabled ? `<p>${ui('Reminder follows the new plan.')}</p>` : ''}
    ${state.deck.activeFocus?.taskID === task.id ? `<p>${ui('Your current timer will continue unchanged.')}</p>` : ''}`,
    ui('Move task'), async () => {
      if (!approved || selectedStart() !== approved.start || approved.onlyThis !== (form.elements.moveScope.value !== 'series')) {
        update();
        error(ui('Review the selected time before saving.'));
        return;
      }
      if (!await change(deck => movePlan(deck, task, approved.start, approved.conflicts, approved.repeats, new Date(), approved.onlyThis, manualContext(approved.approval)))) { update(); return; }
      planner({day: dayKey(approved.start), week: context.week, landing: task.id,
        message: ui('Plan saved') + ' · ' + planRange(task, approved.start)});
    });
  const cancel = form.querySelector('footer [data-action="close"]');
  delete cancel.dataset.action;
  cancel.onclick = () => planner(context);
  wireBlockControls(form,task);
  const preview = $('#placementPreview'), save = form.querySelector('[type="submit"]');
  const {planDay, planTime} = form.elements;
  function selectedStart() {
    return plannerInstant(planDay.value, planTime.value, dropped ? null : task.dueAt);
  }
  function update() {
    const start = selectedStart();
    const onlyThis = form.elements.moveScope.value !== 'series';
    const next = form.querySelector('[data-next-dates]');
    next.hidden = form.querySelector('[data-move-scope]').hidden =
      task.recurrence === 'none' || !start || start === task.dueAt;
    if (!next.hidden) {
      try { next.textContent = repeatSummary({...task,...occurrenceMove(task,start,onlyThis)}); }
      catch (e) { next.textContent = ui(e.message); }
    }
    approved = null;
    save.disabled = true;
    save.textContent = task.dueAt ? ui('Move task') : ui('Schedule task');
    if (!start || !plannerFits(task, start)) {
      preview.textContent = ui('Choose a valid local time. The entire task must fit between 1583 and 9999.');
      return;
    }
    const conflicts = plannerConflicts(state.deck, task, start);
    const repeats = repeatMoveReview(state.deck,task,start,calendarIntervals,new Date(),currentFocusEnd());
    const warning = deadlineWarning(task.deadlineDay, lastOccupiedDay(start, task.estimatedMinutes), task.availableAt);
    preview.innerHTML = `<strong>${esc(planRange(task, start))}</strong>
      ${isWaiting(task,new Date(start)) ? `<p class="deadline late">${tr('Manual plan is before the earliest start','手动计划早于最早可开始时间')} · ${esc(reminderLabel(task.availableAt))}</p>` : ''}
      <p>${reviewScope()}</p>
      ${repeats.details.length ? `<p class="deadline late">${esc(overlapLabel(repeats))}</p>` : ''}
      ${repeatedDay(start) ? `<p>${ui('New times use the first occurrence of a repeated hour.')}</p>` : ''}
      ${Date.parse(start) < Date.now() ? `<p class="deadline late">${ui('This start is in the past.')}</p>` : ''}
      ${task.deadlineDay ? `<p class="deadline${warning ? ' late' : ''}">${ui('Deadline')} ${task.deadlineDay}${warning ? ' · ' + warning : ''}</p>` : ''}
      ${conflicts.length ? `<p class="deadline late">${ui(conflicts.length > 1 ? '{0} conflicts' : '{0} conflict', conflicts.length)}</p>
        <ul>${conflicts.map(other => `<li>${esc(other.title)}<p>${esc(planRange(other))}</p></li>`).join('')}</ul>`
        : repeats.approval || repeats.hits.length ? '' : `<p>${ui('No conflicts')}</p>`}
      ${repeats.hits.length ? `<p class="deadline late">${esc(repeatWarnings(repeats))}</p>` : ''}
      ${repeats.alternative ? `<button type="button" class="secondary" id="nextOpen">${esc(nextOpenLabel(repeats.alternative))}</button>` : ''}
      ${start === task.dueAt ? `<p>${ui('Choose a different start time.')}</p>` : ''}`;
    if (start === task.dueAt) return;
    if (repeats.alternative) $('#nextOpen').onclick = () => {
      planTime.value = plannerTime(repeats.alternative);
      update();
    };
    approved = {start, conflicts, repeats:repeats.firm, onlyThis, approval:repeats.approval};
    save.textContent = repeats.approval ? ui('Move anyway') : task.dueAt ? ui('Move task') : ui('Schedule task');
    save.disabled = false;
  }
  form.oninput = form.onchange = update;
  update();
}

function recordDuration(seconds) {
  if (seconds < 60) return seconds + tr('s', '秒');
  return minutes(Math.floor(seconds / 60)) + (seconds % 60 ? ' ' + seconds % 60 + tr('s', '秒') : '');
}

function recordLocal(value) {
  const date = new Date(value);
  return dayKey(date) + 'T' + [date.getHours(), date.getMinutes(), date.getSeconds()].map(pad).join(':');
}

function recordSummary(record, task, sample, index) {
  const start = recordLocal(record.startedAt), end = recordLocal(record.endedAt);
  const group = !record.direction || (task && !task.direction && ['Uncategorized', '未分类'].includes(record.direction))
    ? ui('Uncategorized') : record.direction;
  const sameDay = start.slice(0, 10) === end.slice(0, 10);
  const offsetChanged = new Date(record.startedAt).getTimezoneOffset() !== new Date(record.endedAt).getTimezoneOffset();
  const clock = (stamp, local, showDay) => {
    const label = showDay ? local.replace('T', ' ') : local.slice(11);
    const zone = offsetChanged ? new Date(stamp).toTimeString().slice(9, 17) : '';
    return `<time datetime="${esc(stamp)}">${esc(label)}${zone ? ' ' + esc(zone) : ''}</time>`;
  };
  return `<div class="recordSummary"${index == null ? '' : ` id="recordSummary${index}"`}>
    <div><strong>${esc(record.taskTitle)}</strong><b>${recordDuration(record.durationSeconds)}</b></div>
    <p>${esc(group)}${sample ? ' · ' + ui('Sample') : ''}${!task || task.deletedAt ? ' · ' + ui('Deleted task') : ''}</p>
    <p>${clock(record.startedAt, start, true)} – ${clock(record.endedAt, end, !sameDay)}</p>
  </div>`;
}

function focusHistory(context = {period: 'all', query: '', limit: 25}, message = '') {
  const tasks = new Map(state.deck.tasks.map(task => [task.id, task]));
  const samples = new Set(state.samples);
  const canAdd = state.deck.tasks.some(task => !task.deletedAt);
  const periods = {all: ui('All'), today: ui('Today'), week: ui('This week'), month: ui('This month')};
  const form = dialog(ui('Focus history'), `
    <div class="recordFilters">
      <label>${ui('Period')}<select name="period">${Object.entries(periods).map(([value, label]) =>
        option(value, label, context.period)).join('')}</select></label>
      <label>${ui('Search records')}<input name="search" type="search" value="${esc(context.query)}" autocomplete="off"
        placeholder="${ui('Task, direction or note')}" autofocus></label>
    </div>
    <div class="shortcuts recordActions">
      <button id="addRecord" type="button" class="primary" ${canAdd ? '' : 'disabled'}>${icon('plus')} ${ui('Add record')}</button>
      ${recordUndo ? `<button id="undoRecord" class="secondary" type="button">${ui('Undo last change')}</button>` : ''}
    </div>
    ${canAdd ? '' : `<p>${ui('Create or restore a task to add a record.')}</p>`}
    ${message ? `<p class="recordStatus" role="status">${esc(message)}</p>` : ''}
    <p id="recordCount" role="status"></p>
    <p id="recordSample" hidden>${ui('Sample records are excluded from backups and removed with the sample data.')}</p>
    <ul id="recordList" aria-label="${ui('Focus records')}"></ul>
    <button type="button" id="moreRecords" class="secondary" hidden>${ui('Show more records')}</button>`);
  $('#recordCount').before($('#formError'));
  const list = $('#recordList'), more = $('#moreRecords');
  function update() {
    const records = focusRecords(state.deck, context.period, context.query);
    const seconds = records.reduce((total, record) => total + record.durationSeconds, 0);
    const scope = context.period === 'week' ? ' · ' + ui('Week starts Monday') : '';
    $('#recordCount').textContent = records.length
      ? `${ui(records.length === 1 ? '{0} record' : '{0} records', records.length)} · ${ui('{0} total · Full durations', recordDuration(seconds))}${scope}`
      : state.deck.focusSessions.length ? ui('No records match these filters.') : ui('No focus records yet.');
    $('#recordSample').hidden = !records.some(s => samples.has(s.taskID));
    more.hidden = records.length <= context.limit;
    const shown = records.slice(0, context.limit);
    list.innerHTML = shown.map((record, index) => `<li>
      ${recordSummary(record, tasks.get(record.taskID), samples.has(record.taskID), index)}
      ${record.note ? `<p class="recordNote">${esc(record.note)}</p>` : ''}
      ${focusRecordLocked(state.deck, record)
        ? `<p>${ui('Finish the current timer to edit this record.')}</p>`
        : `<div class="shortcuts">
            <button type="button" class="small" aria-describedby="recordSummary${index}" data-edit-record="${index}">${icon('edit')} ${ui('Edit')}</button>
            <button type="button" class="small danger" aria-describedby="recordSummary${index}" data-delete-record="${index}">${icon('trash')} ${ui('Delete')}</button>
          </div>`}
    </li>`).join('');
    list.onclick = event => {
      const button = event.target.closest('button');
      if (!button) return;
      if (button.hasAttribute('data-edit-record')) recordEditor(context, shown[button.dataset.editRecord]);
      if (button.hasAttribute('data-delete-record')) confirmDeleteRecord(context, shown[button.dataset.deleteRecord]);
    };
  }
  function filter() {
    context.period = form.elements.period.value;
    context.query = form.elements.search.value;
    context.limit = 25;
    update();
  }
  form.elements.period.onchange = form.elements.search.oninput = filter;
  more.onclick = () => {
    const firstNew = context.limit;
    context.limit += 25;
    update();
    list.children[firstNew]?.querySelector('button')?.focus();
  };
  $('#addRecord').onclick = () => recordEditor(context);
  if (recordUndo) $('#undoRecord').onclick = async () => {
    if (await change(deck => undoFocusRecord(deck, recordUndo))) {
      clearRecordUndo();
      focusHistory(context, ui('Last change undone.'));
    }
  };
  update();
}

// Commit undo information only after the workspace has actually been saved.
async function saveRecordChange(context, operation, message) {
  let result;
  if (!await change(deck => {
    result = operation(deck);
    return result !== null;
  })) return;
  if (result) recordUndo = result;
  focusHistory(context, result ? message : ui('Record unchanged.'));
}

function returnToHistory(form, context) {
  const cancel = form.querySelector('footer [data-action="close"]');
  delete cancel.dataset.action;
  cancel.onclick = () => focusHistory(context);
}

function confirmDeleteRecord(context, record) {
  const form = dialog(ui('Delete focus record?'), `
    ${recordSummary(record, taskByID(record.taskID), state.samples.includes(record.taskID))}
    ${record.note ? `<p class="recordNote">${esc(record.note)}</p>` : ''}
    <p>${ui('This will remove the record from focus totals and reports. The task will stay unchanged.')}</p>`,
    ui('Delete record'), () => saveRecordChange(context, deck => deleteFocusRecord(deck, record), ui('Record deleted.')));
  returnToHistory(form, context);
  form.querySelector('[type="submit"]').classList.add('confirmDelete');
  form.querySelector('footer button').focus();
}

// Find the most recent free 25 minutes, including on a new profile with sample records.
function suggestedRecord() {
  const {activeFocus, focusSessions} = state.deck;
  const length = 25 * 60000;
  let end = Math.min(Date.now(), activeFocus ? Date.parse(activeFocus.initiatedAt) : Infinity);
  const records = focusSessions.slice().sort((a, b) => b.endedAt.localeCompare(a.endedAt));
  for (const record of records) {
    if (Date.parse(record.endedAt) <= end - length) break;
    if (record.startedAt < record.endedAt) end = Math.min(end, Date.parse(record.startedAt));
  }
  return {startedAt: new Date(end - length), endedAt: new Date(end)};
}

function recordTaskOptions(samples) {
  const tasks = [...openTasks(), ...tasksFor(state.deck, 'completed')];
  const names = tasks.map(task => [task.title, task.direction].filter(Boolean).join(' · '));
  const duplicates = values => {
    const seen = new Set(), repeated = new Set();
    for (const value of values) {
      if (seen.has(value)) repeated.add(value);
      seen.add(value);
    }
    return repeated;
  };
  const repeatedNames = duplicates(names);
  const labels = tasks.map((task, index) => {
    const parts = [names[index]];
    if (repeatedNames.has(names[index])) {
      const stamp = recordLocal(task.dueAt || task.completedAt || task.createdAt).slice(0, 16).replace('T', ' ');
      parts.push((task.dueAt ? ui('Plan ') : task.completedAt ? ui('Done ') : ui('Created ')) + stamp);
    }
    if (task.completedAt && (task.dueAt || !repeatedNames.has(names[index]))) parts.push(ui('Completed'));
    if (samples.has(task.id)) parts.push(ui('Sample'));
    return parts.join(' · ');
  });
  const ties = duplicates(labels);
  return tasks.map(({id}, index) => option(id, labels[index] + (ties.has(labels[index]) ? ' · #' + id.slice(0, 8) : ''))).join('');
}

function recordEditor(context, record) {
  const samples = new Set(state.samples);
  const options = record ? '' : recordTaskOptions(samples);
  const times = record || suggestedRecord();
  function fieldsFor(data) {
    const note = data.get('note');
    // A textarea normalizes line endings even when the note was untouched.
    const fields = {note: record?.note?.replace(/\r\n?/g, '\n') === note ? record.note : note};
    if (!record) fields.taskID = data.get('taskID');
    if (!record || data.has('changeTimes')) {
      for (const key of ['startedAt', 'endedAt']) {
        const value = data.get(key);
        // Preserve the original instant in a repeated hour if the wall time did not change.
        const local = value?.length === 16 ? value + ':00' : value;
        fields[key] = local === recordLocal(times[key]) ? times[key] : local;
      }
    }
    return fields;
  }
  const form = dialog(record ? ui('Edit focus record') : ui('Add focus record'), `
    ${record ? recordSummary(record, taskByID(record.taskID), samples.has(record.taskID)) :
      `<label class="recordTask">${ui('Task')}<select name="taskID" required autofocus><option value="">${ui('Choose a task')}</option>${options}</select></label>`}
    <p id="recordSample" hidden>${ui('This record belongs to a sample task. Backups exclude it and removing sample data will delete it.')}</p>
    <label>${ui('Note')}<textarea name="note" rows="3" ${record ? 'autofocus' : ''} placeholder="${ui('What did you work on?')}">${esc(record?.note)}</textarea></label>
    ${record ? `<label class="inline"><input name="changeTimes" type="checkbox">${ui('Change start and end times')}</label>` : ''}
    <div id="recordTimes">
      <p>${record ? ui('Changing the times recalculates duration.') : ui('The suggested time covers the latest 25 free minutes.')} ${ui('Times are local.')}</p>
      <label>${ui('Start')}<input type="datetime-local" name="startedAt" step="1" required value="${recordLocal(times.startedAt)}"></label>
      <label>${ui('End')}<input type="datetime-local" name="endedAt" step="1" required value="${recordLocal(times.endedAt)}"></label>
    </div>
    <p id="recordPreview" role="status"></p>`, record ? ui('Save changes') : ui('Add record'), data => {
      const fields = fieldsFor(data);
      return saveRecordChange(context, deck => record ? editFocusRecord(deck, record, fields) : addFocusRecord(deck, fields),
        record ? ui('Record updated.') : ui('Record added.'));
    });
  returnToHistory(form, context);
  const save = form.querySelector('[type="submit"]');
  const preview = $('#recordPreview');
  function update() {
    const enabled = !record || form.elements.changeTimes.checked;
    $('#recordTimes').hidden = form.elements.startedAt.disabled = form.elements.endedAt.disabled = !enabled;
    $('#recordSample').hidden = !samples.has(record ? record.taskID : form.elements.taskID.value);
    try {
      const info = previewFocusRecord(state.deck, record, fieldsFor(new FormData(form)));
      preview.hidden = !enabled;
      preview.className = 'recordStatus';
      preview.textContent = ui('Duration') + ' · ' + recordDuration(info.durationSeconds);
      save.disabled = !info.changed;
    } catch (e) {
      preview.hidden = false;
      preview.className = 'danger';
      preview.textContent = ui(e.message);
      save.disabled = true;
    }
  }
  form.oninput = form.onchange = update;
  update();
}

const markdownLine = line => line.replace(/\s+/g,' ').replace(/[\\`*_{}\[\]()<>|~&]/g,'\\$&');

function report() {
  const form = dialog(ui('Reports'), `
    <div class="pair noPrint">
      <label>${ui('Period')}<select name="period"><option value="Day">${ui('Day')}</option><option value="Week">${ui('Week')}</option><option value="Month">${ui('Month')}</option></select></label>
      <label>${ui('Date')}<input name="reference" type="date" required value="${dayKey()}" max="9999-12-31"></label>
    </div>
    <div class="shortcuts noPrint">
      <button type="button" class="small" data-action="history">${ui('Focus history')}</button>
      <button type="button" class="small" id="weeklyButton">${tr('Weekly goals & review','周目标与复盘')}</button>
      <button type="button" class="small" id="reportDownload">${ui('Download Markdown')}</button>
      <button type="button" class="small" id="reportPrint">${ui('Print / Save PDF')}</button>
    </div>
    <div id="reportBody" aria-live="polite"></div>`);
  const body = form.querySelector('#reportBody');
  $('#weeklyButton').onclick = openWeeklyReview;
  const save = form.querySelector('#reportDownload');
  const print = form.querySelector('#reportPrint');
  function update() {
    const {period,reference} = form.elements;
    const mode = period.value;
    save.disabled = print.disabled = !reference.validity.valid;
    if (save.disabled) { body.textContent=ui('Select a valid date.'); return; }
    const start = new Date(reference.value+'T00:00:00');
    if (mode==='Week') start.setDate(start.getDate()-(start.getDay()+6)%7);
    if (mode==='Month') start.setDate(1);
    const end = new Date(start);
    if (mode==='Month') end.setMonth(end.getMonth()+1);
    else end.setDate(end.getDate()+(mode==='Week'?7:1));
    const days = [];
    for (const d=new Date(start); d<end; d.setDate(d.getDate()+1)) days.push(dayKey(d));

    const deck = state.deck, now = new Date();
    const inRange = date => date && Date.parse(date)>=start && Date.parse(date)<end;
    const created = deck.tasks.filter(t=>!t.deletedAt && inRange(t.createdAt)).length;
    const done = tasksFor(deck,'completed').filter(t=>inRange(t.completedAt));
    const estimate = done.reduce((total,t)=>total+t.estimatedMinutes,0);
    const review = estimateReview(done, deck.focusSessions);
    const groups = new Map(), notes = [];
    function group(s) {
      if (!groups.has(s.taskID)) groups.set(s.taskID,{title:s.taskTitle,focusSessions:[]});
      return groups.get(s.taskID);
    }
    for (const s of deck.focusSessions) {
      if (Date.parse(s.startedAt)>=end || (Date.parse(s.endedAt)<=start && !inRange(s.startedAt))) continue;
      group(s).focusSessions.push(s);
      if (s.note) notes.push(`${dayKey(s.endedAt)} · ${s.taskTitle} — ${s.note}`);
    }
    const active = deck.activeFocus;
    if (active?.runningSince) group(active).activeFocus = active;
    // Use the same local-day boundaries and fractional allocation as the activity chart.
    const focus = [...groups.values()].map(g=>({
      title:g.title, seconds:days.reduce((n,key)=>n+focusedSeconds(g,key,now),0)
    })).filter(g=>g.seconds).sort((a,b)=>b.seconds-a.seconds);
    const total = focus.reduce((n,g)=>n+g.seconds,0);
    const range = days.length===1 ? days[0] : days[0]+' – '+days.at(-1);
    const summary = ui('{0} created · {1} completed · {2} focused this period', created, done.length, duration(total));
    const coverage = ui('Estimate review · {0} of {1} tracked', review.tracked, done.length);
    const comparison = review.totals ? reviewLine(review.totals) : ui('No tracked completions to compare.');
    const sections = [
      [ui('Completed tasks · {0} current estimate', minutes(estimate)),review.rows.map(row => {
        const t = row.task;
        const revised = t.estimatedMinutes !== row.originalMinutes ? ` · ${ui('Revised to {0}', minutes(t.estimatedMinutes))}` : '';
        return [`${dayKey(t.completedAt)} · ${t.title}${revised}`, reviewLine(row)];
      }),ui('No completed tasks.')],
      [ui('Focus by task this period'),focus.map(g=>[`${duration(g.seconds)} · ${g.title}`]),ui('No focus time recorded.')],
      [ui('Session notes'),notes.map(note=>[note]),ui('No notes recorded.')]
    ];
    body.innerHTML = `<h2>${esc(range)}</h2><p>${esc(summary)}</p>
      <section class="estimateReview"><h3>${esc(coverage)}</h3><p>${esc(comparison)}</p></section>`+
      sections.map(([label,lines,empty])=>
      `<h3>${esc(label)}</h3>`+(lines.length?`<ul>`+lines.map(([line,detail])=>
        `<li>${esc(line)}${detail ? `<span>${esc(detail)}</span>` : ''}</li>`).join('')+`</ul>`:
        `<p>${esc(empty)}</p>`)).join('');
    save.onclick = () => {
      const text = [`# TaskDeck · ${range}`,summary,`## ${coverage}\n\n${comparison}`,...sections.map(([label,lines,empty])=>
        `## ${label}\n\n`+(lines.length?lines.map(([line,detail])=>'- '+markdownLine(line)+(detail?' — '+detail:'')).join('\n'):empty))].join('\n\n');
      download(`TaskDeck-${mode}-${days[0]}.md`,text+'\n','text/markdown;charset=utf-8');
    };
  }
  form.onchange = update;
  form.onsubmit = e => e.preventDefault();
  print.onclick = () => window.print();
  update();
}



function openSmartPlan(preselected = []) {
  const eligible = state.deck.tasks.filter(t => !t.completedAt && !t.deletedAt && t.id !== state.deck.activeFocus?.taskID);
  const key = 'taskdeck.hours.v1';
  let hours = [540,1080];
  try {
    const savedHours = JSON.parse(localStorage.getItem(key));
    if (Array.isArray(savedHours) && savedHours.length === 2 && savedHours[0] < savedHours[1]
      && savedHours.every(v => Number.isInteger(v) && v >= 0 && v <= 1440 && v % 15 === 0)) hours = savedHours;
  } catch { /* Storage is optional for the workday preference. */ }
  const workHoursKey = 'taskdeck.workHours.v1';
  let work = defaultWorkHours();
  try {
    const saved = JSON.parse(localStorage.getItem(workHoursKey));
    parseWorkHours(saved);
    work = saved;
  } catch { /* No usable local overrides. */ }
  const weekdays = tr('Mon Tue Wed Thu Fri Sat Sun','周一 周二 周三 周四 周五 周六 周日').split(' ');
  const names = [...new Set([...eligible.map(t=>t.direction).filter(Boolean),...Object.keys(work.preferred)])].sort();
  const preference = name => Object.hasOwn(work.preferred,name) ? work.preferred[name] : '';
  const workField = (name,value,kind) => `<label><span>${esc(name)}</span>
    <input type="text" autocomplete="off" data-hours="${kind}" value="${esc(value)}" placeholder="09:00-12:00, 14:00-18:00"></label>`;
  const prefsKey = 'taskdeck.smart.v2';
  const prefs = {...scheduleDefaults};
  try {
    const saved = JSON.parse(localStorage.getItem(prefsKey));
    for (const k of Object.keys(prefs)) {
      if (typeof saved?.[k] === typeof prefs[k]) prefs[k] = saved[k];
    }
  } catch { /* Preferences are optional. */ }
  const options = (index, selected = hours[index]) => Array.from({length:96}, (_,i) => {
    const value = (i + index) * 15;
    return '<option value="' + value + '"' + (value === selected ? ' selected' : '') + '>' +
      pad(Math.floor(value / 60)) + ':' + pad(value % 60) + '</option>';
  }).join('');
  const selectedIDs = new Set(preselected);
  const toggle = (key, label) => `<label class="inline"><input type="checkbox" name="${key}" ${prefs[key]?'checked':''}>${label}</label>`;
  const lengths = key => Array.from({length:96}, (_,i) => {
    const value = (i+1)*15;
    return `<option value="${value}" ${value === prefs[key] ? 'selected' : ''}>${minutes(value)}</option>`;
  }).join('');
  const lockText = t => t.scheduleLocked ? tr('Unlock','解锁') : tr('Lock','锁定');
  const form = dialog(tr('Smart schedule','智能排期'), `
    <div class="smartHours">
      <label>${tr('Plan for','目标日期')}<input name="day" type="date" required min="${dayKey()}" max="9999-12-31" value="${dayKey(dateAt(1))}"></label>
      <label>${tr('Start','开始')}<select name="start">${options(0)}</select></label>
      <label>${tr('End','结束')}<select name="end">${options(1)}</select></label>
    </div>
    <div class="smartOptions">
      <label>${tr('Range','排期范围')}<select name="days">${Array.from({length:14}, (_,i) =>
        `<option value="${i+1}" ${i+1===prefs.days?'selected':''}>${i+1} ${tr(i?'days':'day','天')}</option>`).join('')}</select></label>
      ${toggle('weekdaysOnly',tr('Mon–Fri','仅周一至周五'))}
      ${toggle('reserveRepeats',tr('Reserve future repeats','预留未来重复时段'))}
      ${toggle('protectDeadlines',tr('Protect deadlines','尽量守住截止日'))}
      <button type="button" id="previewAffected" class="secondary">${tr('Preview affected tasks','预览受影响的安排')}</button>
      ${toggle('remaining',tr('Remaining time only','仅排剩余工时'))}
      ${toggle('lunch',tr('Lunch','午休'))}
      <label>${tr('From','从')}<select name="lunchStart">${options(0,prefs.lunchStart)}</select></label>
      <label>${tr('Until','至')}<select name="lunchEnd">${options(1,prefs.lunchEnd)}</select></label>
      ${toggle('split',tr('Split tasks','允许分段'))}
      <label>${tr('Min','最短')}<select name="minimum">${lengths('minimum')}</select></label>
      <label>${tr('Max','最长')}<select name="maximum">${lengths('maximum')}</select></label>
    </div>
    <details id="workHours">
      <summary>${tr('Weekly hours and buffers','每周时段与缓冲')}<span id="workIndicator"></span></summary>
      <p>${tr('Leave blank for default hours and weekdays. Use - for a day off. Lunch always applies.',
        '留空沿用默认时间和工作日，填 - 表示休息。自定义时段仍会避开午休。')}</p>
      <p>${tr('Separate ranges with commas. Use 15-minute steps, in order, with no overlaps.',
        '按先后顺序输入时段，以逗号分隔。时间须为整 15 分钟，时段不可重叠。')}</p>
      <div class="workRanges">${weekdays.map((label,i)=>workField(label,work.days[i],'day')).join('')}</div>
      <label>${tr('Minutes after calendar events','日历忙时后缓冲分钟数')}
        <input type="number" min="0" max="60" name="eventBuffer" required value="${work.buffer}"></label>
      ${names.length ? `<p>${tr('Prefer these hours by direction. Other work hours remain available.',
        '按方向优先选用这些时段，排不下时仍可用其他工作时间。')}</p>
        <div class="workRanges">${names.map(name=>workField(name,preference(name),'preference')).join('')}</div>` : ''}
      <p>${tr('Hours and direction names are stored only in this browser.',
        '时段和设置了偏好的方向名称仅保存在此浏览器。')}</p>
      <div class="sectionTitle"><button type="button" class="small" id="resetHours">${tr('Reset','重置')}</button>
        <button type="button" class="secondary" id="saveHours">${tr('Save hours','保存时段')}</button></div>
      <p role="status" id="hoursStatus"></p>
    </details>
    <p id="scheduleStrategy"></p>
    <p>${tr('Timed tasks are excluded. Locks save immediately.','排除正在计时的任务。锁定时间立即保存。')}</p>
    ${calendarIntervals.length ? `<p>${tr('Avoiding imported busy times','已避开导入的忙时')} · ${calendarIntervals.length}</p>` : ''}
    <div class="smartChoices">${eligible.map(t => `<div><label class="inline"><input type="checkbox" name="task" value="${esc(t.id)}" ${t.scheduleLocked?'disabled':selectedIDs.has(t.id)?'checked':''}>
      <span>${esc(t.title)} · ${minutes(t.estimatedMinutes)}<small>${t.dueAt ? dayKey(t.dueAt)+' '+time(t.dueAt) : tr('Inbox','收件箱')}${t.deadlineDay ? ' · '+tr('Due ','截止 ')+esc(t.deadlineDay) : ''}</small></span></label>
      ${t.dueAt ? `<button type="button" class="small" data-lock="${t.id}" aria-pressed="${t.scheduleLocked}">${lockText(t)}</button>` : ''}</div>`).join('') ||
      tr('No eligible tasks.','暂无可排期任务。')}</div>
    <div id="scheduleResult" aria-live="polite"></div>
    ${scheduleUndo ? `<button type="button" class="small" id="undoSchedule">${tr('Undo last schedule','撤销上次排期')}</button>` : ''}`,
    tr('Apply schedule','确认排期'), async () => {
      if (!proposal) return false;
      let undo;
      const ok = await change((deck,copy) => { undo = applySmartPlan(deck,proposal,new Date(),calendarIntervals,runningGoalEnd(copy,clockMode,goal)); });
      if (ok) {
        scheduleUndo = undo;
        const savedWork = persistHours(proposal.options.workHours);
        try { localStorage.setItem(key,JSON.stringify([proposal.startMinute,proposal.endMinute])); } catch { /* Session only. */ }
        try { localStorage.setItem(prefsKey, JSON.stringify(Object.fromEntries(
          Object.keys(scheduleDefaults).filter(k => k !== 'protectDeadlines').map(k => [k,forced.get(k) ?? proposal.options[k]])))); } catch { /* Session only. */ }
        toast(savedWork ? tr('Schedule applied. Undo in Smart schedule.','已排期。可到智能排期中撤销。')
          : tr('Schedule applied. Work hours could not be saved.', '已排期，未能保存时段偏好。'));
      }
      return ok;
    });
  for (const button of form.querySelectorAll('[data-lock]')) button.onclick = async () => {
    if (form.inert) return;
    form.inert = true;
    try {
      const id = button.dataset.lock;
      if (await change(deck => {
        const task = deck.tasks.find(t => t.id === id);
        if (!task?.dueAt || task.completedAt || task.deletedAt || deck.activeFocus?.taskID === id) {
          throw new Error('The selection has changed. Review the tasks again.');
        }
        task.scheduleLocked = !task.scheduleLocked;
      })) {
        const task = state.deck.tasks.find(t => t.id === id);
        const input = button.parentElement.querySelector('input');
        input.checked = false;
        input.disabled = task.scheduleLocked;
        button.textContent = lockText(task);
        button.setAttribute('aria-pressed', task.scheduleLocked);
        refresh();
      }
    } finally { form.inert = false; }
  };
  if (scheduleUndo) $('#undoSchedule').onclick = async () => {
    if (form.inert) return;
    form.inert = true;
    try {
      if (await change((deck,copy) => undoSmartPlan(deck,scheduleUndo,new Date(),calendarIntervals,runningGoalEnd(copy,clockMode,goal)))) {
        scheduleUndo = null;
        modal.close();
        toast(tr('Schedule undone.','已撤销排期。'));
      }
    } finally { form.inert = false; }
  };
  let proposal;
  const output = $('#scheduleResult'), submit = form.querySelector('[type=submit]');
  const normalSubmit = submit.textContent;
  const dayFields = [...form.querySelectorAll('[data-hours=day]')];
  const preferenceFields = [...form.querySelectorAll('[data-hours=preference]')];
  function readHours() {
    let issue;
    for (const field of [...dayFields,...preferenceFields]) {
      try {
        workWindows(field.value,field.dataset.hours === 'day');
        field.removeAttribute('aria-invalid');
      } catch (err) {
        field.setAttribute('aria-invalid','true');
        issue = err;
      }
    }
    if (issue) throw issue;
    const days = dayFields.map(field=>field.value.trim());
    const preferred = Object.fromEntries(preferenceFields.map((field,i)=>[names[i],field.value.trim()]).filter(([,v])=>v));
    const buffer = form.elements.eventBuffer.valueAsNumber;
    const next = {days,preferred,buffer};
    parseWorkHours(next);
    return next;
  }
  function persistHours(next) {
    try { localStorage.setItem(workHoursKey, JSON.stringify(next)); return true; }
    catch { return false; }
  }
  $('#saveHours').onclick = () => {
    try {
      $('#hoursStatus').textContent = persistHours(readHours()) ? tr('Hours saved.', '已保存时段偏好。')
        : tr('Hours could not be saved. Check browser storage.', '无法保存时段偏好，请检查浏览器存储。');
    } catch (err) { $('#hoursStatus').textContent = ui(err.message); }
  };
  $('#resetHours').onclick = () => {
    for (const field of [...dayFields,...preferenceFields]) field.value = '';
    form.elements.eventBuffer.value = 0;
    refresh();
  };
  $('#workHours').oninput = refresh;
  const forced = new Map();
  $('#previewAffected').onclick = () => {
    form.elements.protectDeadlines.checked = true;
    let workHours;
    try { workHours = readHours(); } catch (err) { error(ui(err.message)); return; }
    const ids = new Set(affectedBookings(state.deck,form.elements.day.value,new Date(),
      {days:Number(form.elements.days.value),busy:calendarIntervals,focusUntil:runningGoalEnd(state,clockMode,goal),workHours}));
    for (const field of form.querySelectorAll('[name=task]')) field.checked = !field.disabled && ids.has(field.value);
    refresh();
    if (!ids.size) output.textContent = tr('No movable future bookings with conflicts or late finishes in range.',
      '范围内没有可移动且冲突或超期的未来安排。');
    output.scrollIntoView({block:'nearest'});
  };
  function refresh() {
    proposal = null;
    submit.disabled = true;
    let workHours;
    $('#hoursStatus').textContent = '';
    try {
      workHours = readHours();
      const custom = workHours.days.some(Boolean) || Object.keys(workHours.preferred).length || workHours.buffer;
      $('#workIndicator').textContent = custom ? tr(' · Custom', ' · 自定义') : '';
    } catch (err) {
      output.textContent = $('#hoursStatus').textContent = ui(err.message);
      return;
    }
    const protect = form.elements.protectDeadlines.checked;
    for (const key of ['remaining','reserveRepeats']) {
      const field = form.elements[key];
      if (protect && !forced.has(key)) forced.set(key,field.checked);
      if (protect) field.checked = true;
      else if (forced.has(key)) { field.checked = forced.get(key); forced.delete(key); }
      field.disabled = protect;
    }
    $('#scheduleStrategy').textContent = protect
      ? tr('Compare remaining work to reduce late finishes and moves. Started bookings and fixed repeats stay in place.',
        '比较剩余工时，尽量减少超期和移动。保留已开始的安排和固定重复时段。')
        + (calendarIntervals.length ? '' : tr(' No imported busy times. Checking tasks only.',' 未导入日历忙时，仅检查任务。'))
      : tr('Higher priorities first. Preview affected tasks to check for conflicts and late finishes.',
        '优先安排高优先级任务。预览受影响的安排可检查冲突和超期。');
    for (const field of ['lunchStart','lunchEnd']) form.elements[field].disabled = !form.elements.lunch.checked;
    for (const field of ['minimum','maximum']) form.elements[field].disabled = !form.elements.split.checked;
    const data = new FormData(form), ids = data.getAll('task'), day = data.get('day');
    const startMinute = Number(data.get('start')), endMinute = Number(data.get('end'));
    if (!ids.length) { output.textContent = tr('Choose tasks to preview their times.','勾选任务预览时段。'); return; }
    if (day < dayKey() || !plannerBounds(day) || startMinute >= endMinute) {
      output.textContent = tr('Check the day and work hours.','请核对日期与工作时间。'); return;
    }
    try {
      const options = Object.fromEntries(Object.entries(scheduleDefaults).map(([k,v]) =>
        [k, typeof v === 'boolean' ? form.elements[k].checked : Number(form.elements[k].value)]));
      options.workHours = workHours;
      options.busy = structuredClone(calendarIntervals);
      options.focusUntil = runningGoalEnd(state,clockMode,goal);
      const rows = smartPreview(state.deck,ids,day,startMinute,endMinute,new Date(),options);
      const moves = rows.filter(scheduleMoves);
      const changed = new Map(moves.map(r => [r.task.id,{...r.task,dueAt:r.start,plannedBlocks:r.plannedBlocks}]));
      const projected = state.deck.tasks.map(t => changed.get(t.id) ?? t);
      const days = [...new Set([day,...[...changed.values()].flatMap(scheduleParts).map(p => dayKey(p.startAt))])].sort();
      output.innerHTML = `<div class="sectionTitle">${moves.length} ${tr('to move','项改期')}</div>` +
        days.map(d => {
          const {planned,excess} = budget({...state.deck,tasks:projected},new Date(plannerBounds(d).start));
          return `<div class="smartRow"><span>${d}</span><strong>${minutes(planned)} / ${minutes(state.deck.budgetMinutes)}
            ${excess ? '<span class="late">'+tr('Over ','超出 ')+minutes(excess)+'</span>' : ''}</strong></div>`;
        }).join('') + rows.map(({task,start,fullyTracked,held,affectedParts}) => {
          const parts = scheduleParts(changed.get(task.id) ?? task);
          const last = parts.at(-1);
          const delay = task.project && last ? Math.ceil((Date.parse(last.startAt)+last.minutes*60000-Date.parse(task.project.deadlineAt))/60000) : 0;
          const delivery = task.project ? '<br>'+esc(task.project.name)+' · '+tr('Deliver by ','交付 ')+esc(reminderLabel(task.project.deadlineAt))
            + (delay > 0 ? ' · '+tr('Late by ','晚交 ')+minutes(delay) : !last ? ' · '+tr('Unscheduled','尚未安排') : '') : '';
          const late = last && task.deadlineDay && lastOccupiedDay(last.startAt,last.minutes) > task.deadlineDay;
          const available = task.availableAt ? '<br>' + tr('Earliest start ','最早可开始 ') + esc(reminderLabel(task.availableAt)) : '';
          const risk = deadlineBeforeAvailability(task) ? '<br>'+tr('Deadline is before the earliest start','截止日早于最早可开始时间') : '';
          const span = list => list.map(p => {
            const end = new Date(Date.parse(p.startAt)+p.minutes*60000);
            return dayKey(p.startAt)+' '+time(p.startAt)+' – '+(dayKey(end) === dayKey(p.startAt) ? '' : dayKey(end)+' ')+time(end);
          }).join('<br>');
          const before = affectedParts ? tr('Affected blocks','受影响时段') + ' · ' + span(affectedParts)
            : task.dueAt ? span(scheduleParts(task)) : tr('Inbox','收件箱');
          const result = held ? tr('Started booking or fixed repeat · unchanged','已开始或固定重复计划 · 保留原时段')
            : fullyTracked ? tr('Estimate reached · unchanged','已达估时 · 保留原计划')
            : !start && task.project ? tr('Check project order, prerequisites and open time · unchanged','请核对前置任务、项目顺序和空档 · 保留原计划')
            : !start && affectedParts ? before+'<br>'+tr('No continuous gap preserves block lengths and order · unchanged',
              '没有足够的连续空档保留各段时长和顺序，原计划不变')
            : !start ? (options.split ? tr('No room for all parts within block limits · unchanged','分段时长或空档不足 · 保留原计划')
              : tr('No continuous slot in work hours · unchanged','工作时间内缺少连续空档 · 保留原计划'))
            : (changed.has(task.id) ? before+' →<br>' : tr('Unchanged','无需调整')+'<br>') + span(parts);
          return `<div class="smartRow"><span>${esc(task.title)}</span><strong class="${late || delay > 0 || risk || !start?'late':''}">${result}${available}${delivery}${risk}${late?' · '+tr('Past deadline','超出截止日'):''}</strong></div>`;
        }).join('');
      proposal = {day,startMinute,endMinute,rows,options,context:scheduleContext(state.deck)};
      const lateMoves = [...changed.values()].some(t=>{
        const last = t.project && scheduleParts(t).at(-1);
        return last && Date.parse(last.startAt)+last.minutes*60000 > Date.parse(t.project.deadlineAt);
      });
      submit.textContent = lateMoves ? tr('Accept late finish and apply','确认晚交并应用') : normalSubmit;
      submit.disabled = !moves.length;
    } catch (e) { output.textContent = ui(e.message); }
  }
  form.onchange = refresh;
  refresh();
}

// Command palette. Index labels in both languages, keeping user text out of the translation tables.
function commandEntries(raw, tasksOnly, tasks) {
  const normalize = value => value.normalize('NFKC').toLowerCase();
  const words = normalize(raw).split(/\s+/).filter(Boolean);
  const entries = [];
  function matches(text) {
    if (!words.length) return true;
    const value = normalize(text);
    return words.every(word => value.includes(word));
  }
  function add(id, symbol, en, zh, keys = '', aliases = '') {
    if (matches([en, zh, aliases, keys && keys + ' keyboard shortcuts 快捷键'].join(' '))) {
      entries.push({id, symbol, title: tr(en, zh), keys});
    }
  }
  if (!tasksOnly) {
    add('new', 'plus', 'Add task', '添加任务', 'N', 'new create 新建 创建');
    add('search', 'search', 'Search tasks', '全局搜索', '/', 'find 查找');
    add('choose', 'play', 'Start focus on a task', '选择任务开始专注', '', 'timer 计时');
    add('daily', 'today', 'Daily review', '每日回顾', '', '早间规划 晚间复盘 重点 morning evening top 3');
    add('planner', 'week', 'Planner', '日程', '', 'schedule calendar 日历 计划');
    if (typeof openSmartPlan === 'function') {
      add('smart', 'clock', 'Smart schedule', '智能排期', '', 'auto schedule 智能安排 自动规划 智能计划');
    }
    add('inbox', 'inbox', 'Inbox', '收件箱');
    add('today', 'today', 'Today', '今日任务', '', '今天');
    add('overdue', 'overdue', 'Past days', '往日未完成', '', '逾期 过期 overdue');
    add('tomorrow', 'tomorrow', 'Tomorrow', '明天', '', '明日');
    add('week', 'week', 'Next 7 days', '未来 7 天', '', 'week 一周');
    add('all', 'all', 'All tasks', '全部任务', '', '所有');
    add('completed', 'completed', 'Completed', '已完成', '', 'done');
    add('filters', 'filter', 'Filters and saved views', '筛选与已保存视图');
    add('budget', 'clock', 'Daily budget', '每日预算', '', '时间预算');
    add('report', 'bars', 'Reports', '报告', '', 'statistics 报表 统计');
    add('history', 'timer', 'Focus history', '专注记录', '', '专注历史');
    add('settings', 'settings', 'Settings', '设置', '', 'preferences import export language 偏好 导入 导出 语言');
  }
  for (const task of tasks) {
    if (task.completedAt || task.deletedAt) continue;
    const group = task.direction || tr('Uncategorized', '未分类');
    if (!matches(`start focus 开始专注 ${task.title} ${group}`)) continue;
    entries.push({id: 'focus', taskID: task.id, title: task.title, symbol: 'play',
      detail: group + ' · ' + minutes(task.estimatedMinutes)});
  }
  return entries;
}

function commandTimerWarning() {
  return tr('Finish the current timer before starting a task.', '请先结束当前计时，再开始其他任务。');
}

function startCommandTask(deck, id) {
  // Regular focusStart can switch tasks. This entry point may only start from idle.
  if (deck.activeFocus) throw new Error(commandTimerWarning());
  const task = deck.tasks.find(item => item.id === id && !item.deletedAt && !item.completedAt);
  if (!task || !readyForFocus(task,deck.tasks)) throw new Error(tr('This task changed. Reopen commands.', '任务已变更，请重新打开命令面板。'));
  focusStart(deck, task.id);
}

function openCommandDestination(id) {
  switch (id) {
    case 'new': editor(); break;
    case 'search': $('#query').focus(); $('#query').select(); break;
    case 'planner': planner(); break;
    case 'daily': openDailyReview(); break;
    case 'smart': openSmartPlan(); break;
    case 'filters': filterEditor(); break;
    case 'budget': budgetEditor(); break;
    case 'report': report(); break;
    case 'history': focusHistory(); break;
    case 'settings': dataDialog(); break;
    default: if (Object.hasOwn(labels, id)) navigate(id);
  }
}

function showCommands() {
  if (modal.open) return;
  drawer(false);
  const title = tr('Command palette', '命令面板');
  const form = dialog(title, `
    <div class="commandSearch">
      <button id="commandBack" type="button" hidden aria-label="${tr('Back to commands','返回命令列表')}">${icon('arrow')}</button>
      ${icon('search')}
      <input id="commandQuery" aria-label="${title}" role="combobox" aria-autocomplete="list" aria-expanded="true"
        aria-controls="commandResults" aria-describedby="commandHint" autocomplete="off"
        autocapitalize="off" spellcheck="false" enterkeyhint="go" autofocus>
    </div>
    <div id="commandResults" role="listbox" aria-label="${title}"></div>
    <div id="commandEmpty" role="status" hidden></div>
    <div id="commandHint">
      <span><kbd>↑ ↓</kbd> ${tr('Select','选择')}</span>
      <span><kbd>↵</kbd> ${tr('Run','执行')}</span>
      <span><kbd>Esc</kbd> ${tr('Close','关闭')}</span>
      <span id="commandStatus" role="status"></span>
    </div>`);
  form.classList.add('commandsForm');
  const input = $('#commandQuery'), list = $('#commandResults'), empty = $('#commandEmpty');
  const back = $('#commandBack'), status = $('#commandStatus');
  const tasks = openTasks().filter(task=>readyForFocus(task,state.deck.tasks));
  let entries = [], cursor = 0, tasksOnly = false, composingQuery = false;
  let ignoreCommit = false;

  function select(index) {
    if (!entries.length) return;
    list.children[cursor]?.setAttribute('aria-selected', 'false');
    cursor = (index + entries.length) % entries.length;
    const row = list.children[cursor];
    row.setAttribute('aria-selected', 'true');
    input.setAttribute('aria-activedescendant', row.id);
    row.scrollIntoView({block: 'nearest'});
    const task = entries[cursor].taskID;
    const blocked = !!(task && state.deck.activeFocus);
    status.classList.toggle('blocked', blocked);
    status.textContent = blocked ? commandTimerWarning() : task ? tr('Start focus', '开始专注') : '';
  }

  function renderCommands() {
    entries = commandEntries(input.value, tasksOnly, tasks);
    input.removeAttribute('aria-activedescendant');
    status.textContent = '';
    cursor = 0;
    list.innerHTML = entries.map((entry, i) => {
      const action = entry.taskID ? tr('Start focus', '开始专注') + ' · ' : '';
      const detail = entry.detail || entry.keys;
      const label = action + entry.title + (detail ? ' · ' + detail : '');
      const hint = entry.detail ? `<small>${esc(entry.detail)}</small>`
        : entry.keys ? `<kbd>${esc(entry.keys)}</kbd>` : entry.id === 'choose' ? icon('arrow') : '';
      return `<button type="button" role="option" tabindex="-1" id="commandRow${i}" data-command-index="${i}"
        aria-selected="false" aria-label="${esc(label)}" title="${esc(label)}"
        ${entry.taskID && state.deck.activeFocus ? 'aria-disabled="true"' : ''}>
        ${icon(entry.symbol)}<span>${esc(entry.title)}</span>${hint}</button>`;
    }).join('');
    list.hidden = !entries.length;
    input.setAttribute('aria-expanded', String(!!entries.length));
    empty.hidden = !!entries.length;
    empty.textContent = entries.length ? '' : tasksOnly && !tasks.length
      ? tr('No open tasks. Go back to add one.', '没有待办任务，请返回命令列表添加。')
      : tr('No matches. Try a shorter query.', '没有匹配项，试试更短的关键词。');
    list.scrollTop = 0;
    select(0);
  }

  function mode(choosing) {
    tasksOnly = choosing;
    back.hidden = !choosing;
    input.value = '';
    input.placeholder = choosing ? tr('Search tasks or directions', '按任务或方向搜索')
      : tr('Find commands, shortcuts or tasks', '搜索命令、快捷键或任务');
    input.setAttribute('aria-label', input.placeholder);
    renderCommands();
    input.focus();
  }

  async function execute(index) {
    const entry = entries[index];
    if (!entry || composingQuery || ignoreCommit || form.inert || !form.isConnected || !modal.open) return;
    if (entry.id === 'choose') return mode(true);
    if (entry.taskID) {
      if (state.deck.activeFocus) {
        select(index);
        input.focus();
        return;
      }
      form.inert = true;
      try {
        const savedTask = await change(deck => startCommandTask(deck, entry.taskID));
        if (savedTask && form.isConnected) modal.close();
      } finally {
        form.inert = false;
        if (modal.open && form.isConnected) input.focus();
      }
      return;
    }
    modal.close();
    if (pendingRefresh) refreshWorkspace();
    openCommandDestination(entry.id);
  }

  input.addEventListener('compositionstart', () => { composingQuery = true; });
  input.addEventListener('compositionend', () => {
    composingQuery = false;
    // Some input methods send Enter immediately after committing the selected candidate.
    ignoreCommit = true;
    setTimeout(() => { ignoreCommit = false; }, 0);
    renderCommands();
  });
  input.oninput = event => { if (!composingQuery && !event.isComposing) renderCommands(); };
  input.onkeydown = event => {
    if (composingQuery || event.isComposing || event.keyCode === 229 || ignoreCommit) {
      if (event.key === 'Enter') event.preventDefault();
      return;
    }
    if (event.altKey || event.metaKey || event.ctrlKey || event.shiftKey) return;
    if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
      event.preventDefault();
      select(cursor + (event.key === 'ArrowDown' ? 1 : -1));
    } else if (event.key === 'Enter') {
      event.preventDefault();
      if (!event.repeat) execute(cursor);
    } else if (event.key === 'Escape' && !form.inert) {
      event.preventDefault();
      modal.close();
    }
  };
  modal.oncancel = event => { if (composingQuery || ignoreCommit || form.inert) event.preventDefault(); };
  form.onsubmit = event => { event.preventDefault(); execute(cursor); };
  back.onclick = () => mode(false);
  list.onmousedown = event => { if (event.button === 0) event.preventDefault(); };
  list.onclick = event => {
    const row = event.target.closest('[data-command-index]');
    if (row) execute(Number(row.dataset.commandIndex));
  };
  mode(false);
}

function installCommands() {
  const trigger = document.createElement('button');
  trigger.type = 'button';
  trigger.id = 'commandsButton';
  trigger.className = 'small';
  trigger.setAttribute('aria-haspopup', 'dialog');
  trigger.setAttribute('aria-keyshortcuts', 'Meta+K Control+K');
  const key = /Mac|iPhone|iPad/.test(navigator.platform) ? '⌘K' : 'Ctrl K';
  function translate() {
    const label = tr('Command palette', '命令面板');
    trigger.title = label + ' · ' + key;
    trigger.setAttribute('aria-label', label);
    trigger.innerHTML = `<span aria-hidden="true" class="commandGlyph">⌘</span>
      <span class="commandLabel">${tr('Commands', '命令')}</span><kbd>${key}</kbd>`;
  }
  translate();
  $('header .search').before(trigger);
  trigger.onclick = showCommands;
  new MutationObserver(translate).observe(document.documentElement, {attributeFilter:['lang']});
  document.addEventListener('keydown', event => {
    if (event.defaultPrevented || event.isComposing || event.keyCode === 229 || event.altKey || event.shiftKey ||
        !(event.metaKey || event.ctrlKey) || event.key?.toLowerCase() !== 'k') return;
    if (modal.open && !$('#commandQuery')) return;
    event.preventDefault();
    if (event.repeat) return;
    if (modal.open) $('#commandQuery').focus();
    else showCommands();
  });
}

installCommands();


function openBatchEditor() {
  const candidates = [...batchCandidates];
  if (!candidates.length) return;
  const fields = {dueAt:tr('Reschedule', '改期'), direction:ui('Direction'), priority:ui('Priority')};
  const scope = query() && !limitToList ? tr('Everywhere','全局') : direction || ui(labels[view]);
  const form = dialog(ui('Batch edit'), `
    <p id="batchScope" aria-live="polite"></p>
    <label>${tr('Edit field', '修改字段')}
      <select id="batchField" name="field">${Object.entries(fields).map(([key,label])=>option(key,label,'dueAt')).join('')}</select>
    </label>
    <div data-field="dueAt">
      <label>${tr('Plan date','计划日期')}<input type="date" name="dueAt" value="${dayKey(dateAt(1))}" min="1583-01-01" max="9999-12-31" required></label>
      <p>${tr('Keep times, or use 09:00 for Inbox. Deadlines and custom reminders stay fixed.',
         '保留原计划时间，无计划设为 09:00。截止日期和自定义提醒不变。')}</p>
    </div>
    <div data-field="direction" hidden>
      <label>${ui('Direction')}<input name="direction" required disabled list="batchDirections" maxlength="512"></label>
      <datalist id="batchDirections">${[...new Set(state.deck.tasks.filter(task=>!task.deletedAt).map(task=>task.direction).filter(Boolean))]
        .map(name=>option(name,name,'')).join('')}</datalist>
    </div>
    <div data-field="priority" hidden>
      <label>${ui('Priority')}<select name="priority" disabled>${['normal','important','urgent']
        .map(key=>option(key,ui(key),'important')).join('')}</select></label>
    </div>
    <div class="sectionTitle">
      <p>${tr('Listed open tasks only, excluding running or paused tasks.', '只显示列表内待办，排除专注中或暂停的任务。')}</p>
      <button type="button" class="small" id="batchAll"></button>
    </div>
    <div class="batchRows" id="batchList">${candidates.map(task=>`
      <label class="inline"><input type="checkbox" name="ids" value="${task.id}"><span>${esc(task.title)}</span><small></small></label>`).join('')}
    </div>
    <div class="batchRows" id="batchPreview" hidden></div>
    `, tr('Preview changes','预览修改'), async data => {
      if (pendingRefresh) { error(draftWarning); return false; }
      if (preview) {
        const ok = await change(deck=>applyBatchEdit(deck,preview,calendarIntervals,new Date(),currentFocusEnd()));
        if (ok) {
          scheduleUndo = null;
          toast(tr('Changes saved.', '修改已保存。'));
        }
        return ok;
      }
      try {
        const field = data.get('field');
        const result = previewBatchEdit(state.deck,data.getAll('ids'),field,data.get(field),calendarIntervals,new Date(),currentFocusEnd());
        const scope = field !== 'dueAt' ? '' : '<p>' + (calendarIntervals.length
          ? tr('Checked tasks and imported busy times.', '已检查 TaskDeck 任务和导入的忙时。')
          : tr('Checked TaskDeck tasks only.', '仅检查了 TaskDeck 任务。')) + '</p>';
        $('#batchPreview').innerHTML = scope + result.edits.map(({task,before,late,repeats})=>`
          <div>
            <strong>${esc(task.title)}</strong>
            <span>${esc(display(before))} → ${esc(display(task[field]))}</span>
            ${repeats?.hits.length ? `<span class="isLate">${esc(repeatWarnings(repeats))}</span>` : ''}
            ${repeats?.alternative ? `<span>${esc(nextOpenLabel(repeats.alternative))}</span>` : ''}
            ${field === 'dueAt' && isWaiting(task,new Date(task.dueAt)) ? `<span class="isLate">${tr('Plan is before the earliest start','计划早于最早可开始时间')}</span>` : ''}
            ${repeats?.details.length ? `<span class="isLate">${esc(overlapLabel(repeats))}</span>` : ''}
            ${late ? `<span class="isLate">${ui('Planned after deadline')}</span>` : ''}
          </div>`).join('');
        preview = result;
        update();
        submit.focus();
      } catch (err) { error(err.message); }
      return false;
    }, `<button type="button" class="small" id="batchBack" hidden>${tr('Back', '返回')}</button>`);
  const submit = form.querySelector('[type=submit]');
  const checkboxes = [...form.querySelectorAll('[name=ids]')];
  const field = $('#batchField');
  let preview;
  function display(value) {
    if (field.value === 'priority') return ui(value);
    if (field.value === 'direction') return value || ui('Uncategorized');
    return value ? dayKey(value) + ' ' + time(value) : ui('Inbox');
  }
  function update() {
    const total = checkboxes.filter(input=>input.checked).length;
    $('#formError').textContent = '';
    $('#batchScope').textContent = scope + ' · ' + total + ' / ' + candidates.length + tr(' selected',' 已选');
    $('#batchAll').textContent = total === candidates.length ? tr('Clear','清空') : tr('Select all','全选');
    $('#batchList').hidden = $('#batchAll').parentElement.hidden = field.parentElement.hidden = !!preview;
    $('#batchPreview').hidden = $('#batchBack').hidden = !preview;
    for (const group of form.querySelectorAll('[data-field]')) {
      group.hidden = !!preview || group.dataset.field !== field.value;
      group.querySelector('input, select').disabled = group.hidden;
    }
    if (!preview) form.querySelectorAll('#batchList small').forEach((el,i)=>el.textContent = display(candidates[i][field.value]));
    submit.disabled = !total;
    submit.textContent = preview
      ? tr(preview.edits.length === 1 ? 'Apply to 1 task' : `Apply to ${preview.edits.length} tasks`, `确认修改 ${preview.edits.length} 项`)
      : tr(`Preview changes (${total})`, `预览修改（${total}）`);
  }
  $('#batchBack').onclick = () => { preview = undefined; update(); field.focus(); };
  $('#batchAll').onclick = () => {
    const all = checkboxes.every(input=>input.checked);
    checkboxes.forEach(input=>input.checked = !all);
    update();
  };
  form.onchange = update;
  update();
}

function openDailyReview(mode = new Date().getHours() >= 17 ? 'evening' : 'morning') {
  const form = dialog(tr('Daily review', '每日回顾'), `
    <div id="dailyReview">
      <div class="dailyTabs">
        <div role="group" aria-label="${tr('Review type', '回顾类型')}">
          <button type="button" data-daily-mode="morning">${tr('Morning plan', '早间规划')}</button>
          <button type="button" data-daily-mode="evening">${tr('Evening review', '晚间复盘')}</button>
        </div>
        <time id="dailyDate"></time>
      </div>
      <div id="dailyTop" aria-live="polite"></div>
      <div id="dailyBody"></div>
    </div>`);
  let review, scope = 'open', limit = 30, query = '';
  const body = $('#dailyBody');
  const filters = {
    open: tr('All open', '全部待办'), overdue: tr('Carried over', '此前遗留'),
    pastDeadline: tr('Past deadline', '已过截止日'), deadlines: tr('Due today', '今日截止'), planned: tr('Planned today', '今日安排')
  };
  const heading = (title, detail) => `<div class="dailyHeading"><h3>${title}</h3><span>${detail}</span></div>`;
  const empty = message => `<p class="dailyEmpty">${message}</p>`;

  function paintTop() {
    const count = review.top.filter(task => task.completedAt).length;
    const carried = dailyPreferences(state.deck, state.daily)?.tomorrow?.ids ?? [];
    const carryButton = task => {
      if (task.completedAt) return '';
      const enabled = carried.includes(task.id);
      const label = enabled ? tr('Remove from tomorrow','取消带到明天') : tr('Carry to tomorrow','带到明天');
      return `<button type="button" class="icon" data-daily-carry="${task.id}" title="${label}"
          aria-pressed="${enabled}" aria-label="${label} · ${esc(task.title)}">${icon(enabled ? 'check' : 'arrow')}</button>`;
    };
    $('#dailyTop').innerHTML = heading(tr("Today's top 3", '今天最重要的三项'),
      `${count}/${review.top.length} ${tr('done', '已完成')}`) +
      (review.top.length ? review.top.map((task, index) => `
        <div class="dailyChoice${task.completedAt ? ' isDone' : ''}">
          <span>${task.completedAt ? icon('check') : '0' + (index + 1)}</span>
          <strong>${esc(task.title)}</strong><time>${minutes(task.estimatedMinutes)}</time>
          ${mode === 'morning' ? `<button type="button" class="icon" data-daily-remove="${task.id}"
            aria-label="${tr('Remove from top 3', '从重点中移除')} · ${esc(task.title)}">${icon('close')}</button>` : carryButton(task)}
        </div>`).join('') : empty(mode === 'morning'
          ? tr('Choose up to three. Removing a pick also removes it from tomorrow.', '最多选择三项。移出重点也会取消带到明天。')
          : tr('No priorities chosen today.', '今天未设置重点任务。')));
    if (mode === 'evening' && review.top.length > count) {
      $('#dailyTop').insertAdjacentHTML('beforeend', `<p>${tr('Use the arrow to keep a pick tomorrow without changing its plan.', '点箭头把重点带到明天，计划不变。')}</p>`);
    }
  }

  function morning() {
    const {plan} = review;
    body.innerHTML = `
      <div class="dailyBudget">
        <span>${tr('Scheduled', '已安排')} <b>${minutes(plan.planned)}</b> / ${minutes(state.deck.budgetMinutes)}</span>
        <strong class="${plan.excess ? 'isLate' : ''}">${minutes(plan.excess || plan.available)}
          ${plan.excess ? tr('over budget', '超出预算') : tr('left', '剩余')}</strong>
      </div>
      <div class="dailyFilters" role="group" aria-label="${tr('Filter tasks', '筛选任务')}">
        ${Object.entries(filters).map(([key,label]) => `<button type="button" data-daily-scope="${key}" aria-pressed="${key === scope}">
          <span>${label}</span><b>${review[key].length}</b></button>`).join('')}
      </div>
      <input type="search" id="dailySearch" autocomplete="off" value="${esc(query)}"
        aria-label="${tr('Search tasks or directions', '搜索任务或方向')}" placeholder="${tr('Search tasks or directions', '搜索任务或方向')}">
      <p class="dailyHint" role="status">${review.top.length === 3
        ? tr('Remove a priority above to choose another.', '先移除上方的一项重点，再选择其他任务。')
        : tr('Choosing a priority does not change the plan.', '选择重点不会调整原计划。')}</p>
      <div id="dailyList"></div>`;
    $('#dailySearch').oninput = event => {
      query = event.target.value;
      limit = 30;
      candidates();
    };
    candidates();
  }

  function candidates() {
    const needle = query.trim().toLowerCase();
    const tasks = review[scope].filter(task => !needle || [task.title,task.direction].some(s => s.toLowerCase().includes(needle)));
    const selected = new Set(review.top.map(task => task.id));
    $('#dailyList').innerHTML = tasks.length ? tasks.slice(0, limit).map(task => {
      const chosen = selected.has(task.id);
      const shown = visibleStart(task,review.day);
      const day = shown && dayKey(shown);
      const plan = !day ? tr('Inbox', '收件箱') : day === review.day ? time(shown) : day;
      const deadline = task.deadlineDay ? tr('Deadline ', '截止 ') + task.deadlineDay : '';
      const info = [task.direction, plan, deadline, task.completedAt && tr('Done', '已完成')].filter(Boolean).join(' · ');
      return `<button type="button" class="dailyCandidate" data-daily-pick="${task.id}" aria-pressed="${chosen}"
          ${task.completedAt || (!chosen && selected.size === 3) ? 'disabled' : ''}>
        ${icon(chosen ? 'check' : task.completedAt ? 'completed' : 'plus')}
        <span>${esc(task.title)}<small>${esc(info)}</small></span>
        <time>${minutes(task.estimatedMinutes)}</time>
      </button>`;
    }).join('') + (tasks.length > limit ? `<button type="button" class="small" data-daily-more>${tr('Show more', '显示更多')}</button>` : '')
      : empty(needle ? tr('No matches.', '没有匹配项。') : tr('No tasks here.', '这里暂无任务。'));
  }

  function evening(now) {
    const rows = items => items.map(row => `
      <div class="dailyResult">
        <span>${esc(row.title)}${row.archived ? `<small>${tr('Deleted task', '已删除任务')}</small>` : ''}</span>
        <time>${row.actual === null ? tr('Untracked', '未记录') : recordDuration(row.actual)}
          <span>/ ${row.estimate === null ? '—' : minutes(row.estimate)}</span></time>
      </div>`).join('');
    const total = review.tomorrowIDs.length;
    const description = tr('Focus today / current estimate', '今日专注 / 当前预估');
    body.innerHTML = `
      <div class="dailyBudget">
        <span>${tr('Focused today', '今日专注')} <b>${recordDuration(review.seconds)}</b></span>
        <span>${tr('As of', '截至')} ${time(now)}</span>
      </div>
      <div class="dailyTomorrow">
        <p>${tr('Review unfinished plans through today. Running and paused timers are excluded.',
          '预览今天及此前的未完成计划，不含正在计时或已暂停的任务。')}</p>
        <button type="button" class="primary" data-daily-tomorrow ${total ? '' : 'disabled'}>
          ${tr('Plan for tomorrow', '预排到明天')} · ${total}${icon('arrow')}
        </button>
      </div>
      ${heading(tr('Completed today', '今日完成') + ' · ' + review.done.length, description)}
      ${rows(review.done) || empty(tr('No tasks completed today.', '今天还没有完成的任务。'))}
      ${review.other.length ? heading(tr('Other focus', '其他专注') + ' · ' + review.other.length, description) + rows(review.other) : ''}`;
  }

  function draw() {
    const now = new Date();
    review = dailyReview(state.deck, state.daily, now);
    $('#dailyDate').dateTime = review.day;
    $('#dailyDate').textContent = fmt(now, {month: 'short', day: 'numeric', weekday: 'short'});
    for (const button of form.querySelectorAll('[data-daily-mode]')) {
      button.setAttribute('aria-pressed', String(button.dataset.dailyMode === mode));
    }
    paintTop();
    if (mode === 'morning') morning();
    else evening(now);
  }

  form.addEventListener('click', async event => {
    const control = event.target.closest('#dailyReview button');
    if (!control || form.inert) return;
    const data = control.dataset;
    if (review.day !== dayKey()) return openDailyReview();
    if (data.dailyMode) {
      mode = data.dailyMode;
      draw();
    } else if (data.dailyScope) {
      scope = data.dailyScope;
      limit = 30;
      for (const button of form.querySelectorAll('[data-daily-scope]')) {
        button.setAttribute('aria-pressed', String(button === control));
      }
      candidates();
    } else if (data.dailyMore !== undefined) {
      const first = limit;
      limit += 30;
      candidates();
      $('#dailyList').children[first]?.focus();
    } else if (data.dailyTomorrow !== undefined) {
      if (pendingRefresh) return error(draftWarning);
      if (review.tomorrowIDs.length) openSmartPlan(review.tomorrowIDs);
    } else if (data.dailyPick || data.dailyRemove || data.dailyCarry) {
      const id = data.dailyPick || data.dailyRemove || data.dailyCarry;
      const ids = review.top.map(task => task.id);
      const next = ids.includes(id) ? ids.filter(item => item !== id) : [...ids, id];
      form.inert = true;
      let ok;
      try {
        ok = await change((deck, copy) => {
          const result = data.dailyCarry ? toggleDailyCarry(deck, copy.daily, id, review.day)
            : setDailyPriorities(deck, copy.daily, next, review.day);
          if (result === null) throw new Error(tr('Tasks or date changed. Reopen the daily review.', '任务或日期已变更，请重新打开每日回顾。'));
          copy.daily = result;
        });
      } finally { form.inert = false; }
      if (!ok || !form.isConnected || !modal.open) return;
      const scroll = modal.scrollTop;
      draw();
      const focus = data.dailyCarry ? form.querySelector(`[data-daily-carry="${id}"]`) : data.dailyRemove ? form.querySelector('[data-daily-remove]') : form.querySelector(`[data-daily-pick="${id}"]`);
      (focus || $('#dailySearch') || form.querySelector('[data-daily-mode]')).focus({preventScroll:true});
      modal.scrollTop = scroll;
    }
  });
  draw();
}

// Templates are optional, device-local raw text. Reopening a template always
// recalculates relative dates and shows a draft, never a committed task.
function quickTemplateDialog() {
  const key = 'taskdeck.quickTemplates.v1';
  const draft = quickTemplates([quickField.value])[0];
  let previous, lines = [], writable = true;
  try {
    previous = localStorage.getItem(key);
    const savedLines = previous === null ? [] : JSON.parse(previous);
    writable = Array.isArray(savedLines) && savedLines.length <= 20 && savedLines.every(line => typeof line === 'string');
    lines = quickTemplates(savedLines);
  } catch { writable = false; }
  const examples = [
    tr('Every Friday at 4pm write report 30 minutes', '每周五下午四点写周报 30分钟'),
    tr('By next Wednesday draft paper 6 hours high priority', '下周三之前完成论文初稿 6小时 高优先级'),
    tr('Draft @tomorrow/14:30 30m #Design !1', '撰写初稿 @明天/14:30 30m #设计 !1')
  ];
  const all = [...lines, ...examples];
  const button = (line, index) => `<button class="secondary" type="button" data-template="${index}">${esc(line)}</button>`;
  const form = dialog(ui('Quick templates'), `
    <p>${tr('Choose a line to replace the quick draft. Relative dates are recalculated. Keep up to 20 templates in this browser.', '选择模板可替换快速添加草稿，并重新计算相对日期。此浏览器最多保存 20 条模板。')}</p>
    <button id="saveTemplate" class="primary" type="button" ${!writable || !draft || lines.includes(draft) || lines.length >= 20 ? 'disabled' : ''}>
      ${tr('Save current line as template', '将当前原文存为模板')}</button>
    ${lines.map((line, index) => `<div class="templateRow">${button(line, index)}
      <button type="button" class="small" data-remove-template="${index}">${ui('Delete')}</button></div>`).join('')}
    <div class="sectionTitle">${tr('Try an example', '试用示例')}</div>
    ${examples.map((line, index) => button(line, lines.length + index)).join('')}`);
  if (!writable) error(tr('Template storage is unavailable. Your tasks are unaffected.', '模板存储不可用，已有任务不受影响。'));
  function persist(next) {
    try {
      if (!writable || localStorage.getItem(key) !== previous) {
        error(tr('Templates changed elsewhere. Reopen this list to refresh.', '其他页面已修改模板，请重新打开此列表。'));
        return;
      }
      localStorage.setItem(key, JSON.stringify(quickTemplates(next)));
      quickTemplateDialog();
    } catch { error(tr('Could not save templates in this browser.', '无法在此浏览器保存模板。')); }
  }
  $('#saveTemplate').onclick = () => persist([draft, ...lines]);
  form.querySelectorAll('[data-template]').forEach(control => {
    control.onclick = () => {
      quickField.value = all[Number(control.dataset.template)];
      literalTitle = false;
      renderQuickPreview();
      modal.close();
      quickField.focus({preventScroll:true});
    };
  });
  form.querySelectorAll('[data-remove-template]').forEach(control => {
    control.disabled = !writable;
    control.onclick = () => persist(lines.filter((_, index) => index !== Number(control.dataset.removeTemplate)));
  });
}

function openWeeklyReview() {
  const form = dialog(tr('Weekly goals & review','周目标与复盘'), `
    <div class="sectionTitle">
      <button type="button" data-action="report" class="small">${ui('Reports')}</button>
      <span id="weekKey"></span>
    </div>
    <div id="weeklyReview">
      <div>
        <section id="weekGoals" aria-live="polite"></section>
        <section id="weekStale"></section>
      </div>
      <div id="weekAnalysis"></div>
    </div>`);
  let query = '', review, comparisonWeek, proposed;
  const heading = (title,info='') => `<div class="dailyHeading"><h3>${title}</h3><span>${info}</span></div>`;
  const durationLabel = seconds => duration(seconds) +
    (seconds >= 60 && seconds % 60 ? ' ' + duration(seconds%60) : '');
  const candidate = task => `<button type="button" class="weekCandidate" data-goal="${task.id}">
    ${icon('plus')}<span>${esc(task.title)}</span><small>${minutes(task.estimatedMinutes)}</small></button>`;
  function candidates() {
    const choices = openTasks().filter(task=>!review.goals.some(goal=>goal.id===task.id)
       && !review.unfinished.some(previous=>previous.id===task.id)
       && (!query || (task.title+' '+task.direction).toLocaleLowerCase().includes(query.toLocaleLowerCase())));
    $('#weeklyOptions').innerHTML = choices.map(candidate).join('') || `<p>${tr('No matches','暂无可选任务')}</p>`;
  }
  function comparisonRow(row) {
    const {task,original,current,weeks} = row;
    const open = task && !task.completedAt;
    const editable = open && state.deck.activeFocus?.taskID !== task.id;
    const repeated = open && weeks > 1 ? tr(' · '+weeks+' saved weeks',' · 已承诺 '+weeks+' 周') : '';
    const title = task ? task.title : tr('Deleted or unavailable task','任务已删除或不可用');
    return `<div class="commitmentRow">
      <div><strong>${esc(title)}</strong><small>${minutes(original)} → ${minutes(current)}${repeated}</small></div>
      ${editable ? `<button type="button" class="small" data-week-edit="${task.id}">${tr('Edit','编辑')}</button>` : ''}
      ${editable && !task.scheduleLocked ? `<button type="button" class="small" data-week-replan="${task.id}">${tr('Replan','重排')}</button>` : ''}
    </div>`;
  }
  const tracked = seconds => seconds === null ? tr('Untracked','未计时') :
    seconds === 0 ? tr('0s','0秒') : exact(seconds);
  function projectLabels(p) {
    const title = p.name ?? (tr('Former project ','原项目 ')+p.id.slice(0,8));
    const effort = [
      tr('Committed ','周承诺 ')+(p.committed === null ? tr('Not saved','未记录') : minutes(p.committed)),
      p.latest ? tr('Latest ','最新安排 ')+minutes(p.latest) : tr('No bookings for the week','该周未安排'),
      tr('Actual ','实际专注 ')+tracked(p.actual)
    ].join(' · ');
    const outlook = [];
    if (p.promised) outlook.push(tr('Promised ','承诺交付 ')+projectClock(p.promised));
    if (p.deadline && p.deadline !== p.promised) outlook.push(tr('Current deadline ','当前期限 ')+projectClock(p.deadline));
    if (p.finish) {
      outlook.push((p.completed ? tr('Completed ','已完成 ') : tr('Forecast ','预计 '))+projectClock(p.finish));
      function comparison(seconds, target) {
        if (!seconds) return tr('On ','准时达到')+target;
        return (seconds > 0 ? tr('After ','晚于') : tr('Before ','早于'))+target+tr(' by ',' ')+exact(Math.abs(seconds));
      }
      if (p.deadlineSeconds !== null) outlook.push(comparison(p.deadlineSeconds,tr('current deadline','当前期限')));
      if (p.promiseSeconds !== null) outlook.push(comparison(p.promiseSeconds,tr('promise','承诺')));
    } else if (p.name) outlook.push(tr('No forecast yet','暂无法预测'));
    if (p.unbooked !== null && !p.completed && (!p.needsEstimate || p.unbooked > 0))
      outlook.push(tr('Unbooked ','剩余未排 ')+minutes(p.unbooked));
    if (p.needsEstimate) outlook.push(tr('Update estimate','请更新估时'));
    if (p.reviewBookings) outlook.push(tr('Check bookings or dependencies','请核对时段或依赖'));
    return [title,effort,outlook.join(' · ')];
  }
  function projectDetails(projects) {
    if (!projects.length) return '';
    const count = projects.filter(p=>p.attention).length;
    return `<details class="weekEffort"><summary>${icon('down')}${tr('Project review · '+count+' to check','项目周复盘 · '+count+' 项待核对')}</summary>
      <p>${tr('As of ','统计时间 ')+esc(projectClock(new Date().toISOString()))} · ${tr('Saved membership groups commitments and focus. Live forecasts and unbooked work use existing bookings and saved timers, without external calendars. Missing baselines stay unknown.',
        '承诺与专注按保存时的项目归类。预测与剩余未排按当前时段和已存计时计算，未核对外部日历。未记录的承诺不回填。')}</p>
      <div class="weekScroll">${projects.map(p=>{
        const [title,effort,outlook] = projectLabels(p);
        return `<div class="commitmentRow"><div><strong>${esc(title)}</strong><small>${esc(effort)}</small>
          <small class="${p.attention?'projectLate':''}">${esc(outlook)}</small></div></div>`;
      }).join('')}</div></details>`;
  }
  function effortDetails(result) {
    const {saved,breakdown,actual,latest,committed} = result;
    if (!breakdown) return '';
    const metrics = [
      [tr('Recorded on commitments','承诺内已记录'), tracked(breakdown.committedSeconds)],
      [tr('Incidental','临时投入'), tracked(breakdown.incidentalSeconds)]
    ];
    if (result.routineMinutes) {
      metrics[0][0] = tr('Original tasks','原任务已记录');
      metrics.splice(1,0,[tr('Routines','例行已记录'),tracked(breakdown.routineSeconds)]);
    }
    const note = tr('Grouped by the saved plan. Status is current.','按保存时的任务归类，显示当前完成状态。');
    const rows = breakdown.rows.map(({task,committedMinutes,seconds,routine})=>{
      const group = committedMinutes === null ? tr('Incidental','临时投入')
        : (routine ? tr('Routine ','预计例行 ') : tr('Committed ','已承诺 '))+minutes(committedMinutes);
      const title = task ? task.title : tr('Deleted or unavailable task','任务已删除或不可用');
      const status = !task ? '' : task.completedAt ? tr(' · Completed',' · 已完成') : tr(' · Open',' · 未完成');
      const elapsed = (seconds === null ? '' : tr('Recorded ','已记录 '))+tracked(seconds);
      return [title, group+' · '+elapsed+status];
    });
    downloadComparison = () => {
      const totals = [
        tr('Saved ','已确认 ')+saved.savedDay,
        tr('Committed ','已承诺 ')+minutes(committed),
        tr('Latest ','最新安排 ')+minutes(latest),
        tr('Actual ','实际专注 ')+tracked(actual)
      ];
      if (result.routineMinutes) totals.push(tr('Projected routine ','预计例行 ')+minutes(result.routineMinutes));
      const projects = result.projects.map(p=>{
        const [title,effort,outlook] = projectLabels(p);
        return '- '+markdownLine(title)+' — '+effort+' · '+outlook;
      });
      if (projects.length) projects.unshift('','## '+tr('Project review','项目周复盘'),'');
      const text = ['# TaskDeck · '+tr('Weekly plan comparison','周计划对照')+' · '+saved.week,'',
        totals.join(' · '),'',metrics.map(parts=>parts.join(' ')).join(' · '),'',note,'',
        ...rows.map(([title,detail])=>'- '+markdownLine(title)+' — '+detail),...projects].join('\n');
      download('TaskDeck-Plan-'+saved.week+'.md',text+'\n','text/markdown;charset=utf-8');
    };
    return `<details class="weekEffort"><summary>${icon('down')}${result.routineMinutes ? tr('Original, routine and incidental focus','原任务、例行与临时投入') : tr('Committed and incidental focus','承诺内与临时投入')}</summary>
      <div class="commitmentTotals">${metrics.map(([label,value])=>`<div><small>${label}</small><strong>${value}</strong></div>`).join('')}</div>
      <p>${note}</p>
      <div class="weekScroll">${rows.map(([title,detail])=>`<div class="commitmentRow">
        <div><strong>${esc(title)}</strong><small>${esc(detail)}</small></div></div>`).join('')}</div>
      <button type="button" class="small" data-week-action="download">${tr('Download comparison as Markdown','下载周对照 Markdown')}</button>
    </details>`;
  }
  let downloadComparison;
  function drawComparison() {
    downloadComparison = null;
    const weeks = review.trends.map(row=>row.start).reverse();
    if (!weeks.includes(comparisonWeek)) comparisonWeek = review.week;
    const result = compareWeekPlan(state,comparisonWeek);
    const {actual,latest,committed,saved,added,changes} = result;
    const unavailable = changes.filter(row=>!row.task).length;
    const moved = changes.filter(row=>row.task && !row.current).length;
    const metric = (name,value) => `<div><small>${name}</small><strong>${value}</strong></div>`;
    const compare = $('#weekComparison');
    compare.innerHTML = `<div class="weekChoice"><h3>${tr('Weekly plan comparison','周计划对照')}</h3>
      <select id="comparisonWeek" aria-label="${tr('Comparison week','对照周')}">
        ${weeks.map((week,i)=>option(week,(i ? '' : tr('This week · ','本周 · '))+week,comparisonWeek)).join('')}
      </select></div>
      <div class="commitmentTotals">
        ${metric(tr('Committed','已承诺'),saved ? minutes(committed) : tr('Not saved','未记录'))}
        ${metric(tr('Latest','最新安排'),minutes(latest))}
        ${metric(tr('Actual','实际专注'),tracked(actual))}
      </div>
      ${saved ? `<p role="status">${esc(saved.savedDay)} ${tr(
        'saved · '+moved+' moved out · '+added+' added · '+unavailable+' unavailable',
        '已确认 · 移出 '+moved+' · 新增 '+added+' · 不可用 '+unavailable)}</p>` : ''}
      <p>${tr('Blocks count by start date. Actual includes saved sessions. Repeat flags mark open tasks committed in multiple weeks.',
        '按时段开始日统计，实际只含已保存的计时。多周标记表示多次承诺且仍未完成。')}</p>
      ${result.routineMinutes ? `<p>${tr('Commitment includes '+minutes(result.routineMinutes)+' of projected repeats. Latest counts existing tasks only.',
        '承诺含预计例行 '+minutes(result.routineMinutes)+'。最新安排只含已生成的任务。')}</p>` : ''}
      ${projectDetails(result.projects)}
      ${effortDetails(result)}
      ${changes.length ? `<div class="weekScroll">${changes.map(comparisonRow).join('')}</div>` : ''}`;
    if (comparisonWeek === review.week && !saved) {
      if (savedStorageAvailable()) {
        const routineCount = proposed?.routines?.length ?? 0;
        const projection = proposed?.routines?.reduce((sum,item)=>sum+item.minutes,0) ?? 0;
        compare.insertAdjacentHTML('beforeend',proposed ? `<p>${proposed.items.length} ${tr('tasks','项')} · ${minutes(latest)}</p>
          ${routineCount ? `<label class="inline"><input type="checkbox" id="includeRoutines" checked>
            ${tr('Include '+routineCount+' projected repeats','将 '+routineCount+' 次预计例行纳入承诺')} · ${minutes(projection)}</label>
            <small>${tr('Fixed repeats only. Completion-based repeats are excluded.','只含固定重复。按完成日重复的任务不计入预计。')}</small>
            <p id="commitmentSum" role="status"></p>` : ''}
          ${proposed.projects?.length ? `<p>${tr('Includes membership IDs and deadlines for '+proposed.projects.length+' projects.',
            '同时保存 '+proposed.projects.length+' 个项目的成员编号与交付时间。')}</p>` : ''}
          <p>${tr('Save once in this browser. Rescheduling will not rewrite this plan.',
              '本周仅保存一次，之后改期不会改写承诺。仅存于本浏览器。')}</p>
          <div class="shortcuts"><button type="button" class="small" data-week-action="cancel">${ui('Cancel')}</button>
            <button type="button" class="primary" data-week-action="confirm">${tr('Confirm','确认保存')}</button></div>`
          : `<button type="button" class="secondary" data-week-action="preview">${tr("Save this week's plan","保存本周承诺")}</button>`);
        const include = $('#includeRoutines');
        if (include) {
          const updateSum = () => {
            $('#commitmentSum').textContent = tr('Total ','共 ')+minutes(latest+(include.checked ? projection : 0));
          };
          include.onchange = updateSum;
          updateSum();
        }
      } else {
        compare.insertAdjacentHTML('beforeend',`<p>${tr('Browser storage is required to save weekly plans.','请先启用浏览器存储再保存本周承诺。')}</p>`);
      }
    }
    $('#comparisonWeek').onchange = event => {
      comparisonWeek = event.target.value;
      proposed = null;
      drawComparison();
      $('#comparisonWeek').focus({preventScroll:true});
    };
  }
  function savedStorageAvailable() { return !locked && saved !== null; }
  function goalRow(task) {
    const carried = review.upcoming.includes(task.id);
    const label = carried ? tr('Cancel carryover','取消顺延') : tr('Carry to next week','顺延到下周');
    return `<div class="weekGoal">
      ${icon(task.completedAt ? 'check' : 'flag')}
      <strong>${esc(task.title)}</strong>
      ${task.completedAt ? '' : `<button type="button" class="icon" data-week-carry="${task.id}"
          aria-pressed="${carried}" title="${label}" aria-label="${label} · ${esc(task.title)}">
          ${icon(carried?'check':'arrow')}</button>`}
      <button type="button" class="icon" data-goal="${task.id}"
        aria-label="${tr('Remove goal','移除目标')} · ${esc(task.title)}">${icon('close')}</button>
    </div>`;
  }
  function draw() {
    review = weeklyReview(state.deck, state.weekly);
    const {week, goals, unfinished, directions, periods, trends, stale} = review;
    $('#weekKey').textContent = tr('Mon ','周一 ') + week;
    $('#weekGoals').innerHTML = heading(tr("This week's goals",'本周目标'),
      `${goals.filter(task=>task.completedAt).length}/${goals.length} ${tr('done','已完成')}`) +
      `<p>${tr('Choose up to three tasks. The arrow carries a goal to next week. Removing it cancels carryover. Plans stay fixed.',
        '从待办选三项以内。箭头可顺延到下周，移除会同时取消顺延，原计划不变。')}</p>` +
      goals.map(goalRow).join('') +
      (goals.length === 3 ? '' : `
        ${unfinished.length ? heading(tr('Unfinished last week','上周未完成')) + unfinished.map(candidate).join('') : ''}
        <input type="search" id="weeklyQuery" value="${esc(query)}" aria-label="${tr('Search tasks or directions','搜索待办或方向')}"
            placeholder="${tr('Search tasks or directions','搜索待办或方向')}">
        <div id="weeklyOptions" class="weekScroll"></div>`);
    if ($('#weeklyQuery')) {
      $('#weeklyQuery').oninput = event => { query = event.target.value; candidates(); };
      candidates();
    }
    $('#weekStale').innerHTML = heading(tr('Stalled tasks','搁置任务'),stale.length) + `
      <p>${tr('Open for 14+ days without recent focus. Excludes future plans and the active timer. Select a task to edit.',
        '至少 14 天未计时的待办，排除未来计划和当前计时任务。点击可编辑。')}</p>
      <div class="weekScroll">${stale.map(task=>`<button type="button" class="weekCandidate" data-week-edit="${task.id}">
        ${icon('edit')}<span>${esc(task.title)}</span></button>`).join('')}</div>`;
    const peak = Math.max(1,...periods);
    $('#weekAnalysis').innerHTML = `
      <section id="weekComparison"></section>
      <section>${heading(tr('By direction this week','本周方向分布'))}
        <p>${tr("Plan uses current estimates for this week's scheduled work. Actual uses saved focus segments and their recorded directions.",
             '计划按本周排期的当前估时统计，实际按计时记录中的方向统计，只含已保存的片段。')}</p>
        ${directions.length ? `<table><thead><tr><th>${ui('Direction')}</th><th>${tr('Planned','计划')}</th>
          <th>${tr('Actual','实际')}</th></tr></thead>
          <tbody>${directions.map(row=>`<tr><th>${esc(row.name || ui('Uncategorized'))}</th><td>${minutes(row.plannedMinutes)}</td>
            <td>${durationLabel(row.focusSeconds)}</td></tr>`).join('')}</tbody></table>` :
          `<p>${tr('No plans or saved focus yet.','暂无计划和计时记录。')}</p>`}
      </section>
      <section>${heading(tr('Recorded focus by time of day','本周专注时段'))}
        ${periods.map((seconds,index)=>`<div class="weekBand">
          <time>${pad(index*6)}–${pad(index*6+6)}</time>
          <progress value="${seconds}" max="${peak}" aria-label="${pad(index*6)}–${pad(index*6+6)}"></progress>
          <span>${durationLabel(seconds)}</span>
        </div>`).join('')}
      </section>
      <section>${heading(tr('Completions over four weeks','近四周完成情况'))}
        <table><thead><tr>
          <th>${tr('Monday','周一')}</th><th>${tr('Tracked','已计时')}</th>
          <th>${tr('Variance','估时偏差')}</th><th>${tr('Late / Dated','延期 / 有日期')}</th>
        </tr></thead><tbody>${trends.map(row=>`<tr>
          <th>${row.start}</th><td>${row.tracked}</td>
          <td>${row.delta == null ? '—' : (row.delta >= 0 ? '+' : '') + row.delta + '%'}</td>
          <td>${row.dated ? row.late + '/' + row.dated : '—'}</td>
        </tr>`).join('')}</tbody></table>
        <p>${tr('Grouped by completion week. Variance compares lifetime focus with original estimates for tracked tasks. Late means finished after the current deadline, or plan day if no deadline. A dash means no sample.',
          '按完成周统计，偏差为有计时任务的累计用时相对初始估时的差值比例。延期指完成日晚于当前截止日，未设截止日时用计划日。破折号表示无样本。')}</p>
      </section>`;
    drawComparison();
  }
  form.addEventListener('click',async event=>{
    const control = event.target.closest('#weeklyReview button');
    if (!control || form.inert) return;
    if (pendingRefresh) return error(draftWarning);
    const {weekEdit,weekReplan,weekAction,goal,weekCarry} = control.dataset;
    if (weekReplan) return openSmartPlan([weekReplan]);
    if (weekAction === 'download') return downloadComparison?.();
    if (weekAction) {
      const stale = tr('The plan changed. Reopen weekly review.','计划有变化，请重新打开周复盘。');
      if (weekAction === 'confirm') {
        form.inert = true;
        try {
          const ok = await change((deck,copy) => {
            const preview = $('#includeRoutines')?.checked === false ? {...proposed,routines:undefined} : proposed;
            if (!savedStorageAvailable() || !proposed || !confirmWeekPlan(copy,preview)) throw new Error(stale);
          });
          if (!ok || !form.isConnected || !modal.open) return;
        } finally { form.inert = false; }
      }
      proposed = weekAction === 'preview' ? previewWeekPlan(state.deck) : null;
      if (proposed && proposed.week !== review.week) { proposed = null; return error(stale); }
      drawComparison();
      ($('#weekComparison [data-week-action]') || $('#comparisonWeek')).focus({preventScroll:true});
      return;
    }
    if (weekEdit) return editor(taskByID(weekEdit));
    const id = weekCarry || goal;
    if (!id) return;
    form.inert = true;
    let ok;
    try {
      ok = await change((deck,copy)=>{
        const result = toggleWeeklyGoal(deck,copy.weekly,id,!!weekCarry,review.week);
        if (result === null) throw new Error(tr('Goals changed. Reopen weekly review.','目标有变化，请重新打开周复盘。'));
        copy.weekly = result;
      });
    } finally { form.inert = false; }
    if (!ok || !form.isConnected || !modal.open) return;
    const scroll = modal.scrollTop;
    draw();
    (form.querySelector(weekCarry ? `[data-week-carry="${id}"]` : `[data-goal="${id}"]`) ||
      $('#weeklyQuery') || form.querySelector('button')).focus({preventScroll:true});
    modal.scrollTop = scroll;
  });
  draw();
}

// File handles live only for this dialog. A normal file input always remains
// available for browsers without read/write handles or when access is denied.
async function openFileMerge(form, file) {
  let handle;
  try {
    if (!file) {
      [handle] = await window.showOpenFilePicker({
        multiple: false, types: [{description: 'TaskDeck JSON', accept: {'application/json': ['.json']}}]
      });
      file = await handle.getFile();
    }
    const source = await readSharedFile(file);
    if (!form.isConnected || !modal.open) return;
    const preview = previewFileMerge(state, source);
    fileMergeDialog(preview, file, handle);
  } catch (e) {
    if (!form.isConnected || !modal.open || e.name === 'AbortError') return;
    if (e.name === 'NotAllowedError' || e.name === 'SecurityError') {
      error(tr('Access denied. Choose a local copy instead.', '未获得文件访问权限，请选择本地副本。'));
    } else if (e.name === 'Error') error(e.message);
    else error(ui('Could not read this TaskDeck backup. Check the format and size (up to 50 MB).'));
  }
}

function fileMergeDialog(preview, file, handle) {
  const {additions, conflicts, projectChanges, localOnly, identical, source} = preview;
  const revision = saved;
  const local = tr('This device', '本机'), remote = tr('File', '文件');
  const label = row => (row.deletedAt ? ui('Trash') + ' · ' : '') + esc(row.title ?? row.taskTitle);
  const captions = {
    title: tr('Title', '标题'),
    notes: tr('Notes', '备注'),
    direction: tr('Direction', '方向'),
    priority: tr('Priority', '优先级'),
    subtasks: tr('Steps', '子任务'),
    plan: tr('Estimate, schedule and repeats', '估时、排期与重复'),
    record: tr('Whole record', '整条记录'),
    estimatedMinutes: tr('Estimate (min)', '预计分钟'),
    originalEstimatedMinutes: tr('Original estimate (min)', '初始预计分钟'),
    dueAt: tr('Planned start', '计划开始'),
    plannedBlocks: tr('Time blocks', '分段时间块'),
    scheduleLocked: tr('Locked', '已锁定'),
    deadlineDay: tr('Deadline', '截止日'),
    reminderEnabled: tr('Reminders enabled', '提醒已开启'),
    reminderAt: tr('Reminder time', '提醒时间'),
    recurrence: tr('Repeat rule', '重复规则'),
    recurrenceInterval: tr('Repeat interval', '重复间隔'),
    recurrenceFromCompletion: tr('Repeat after completion', '按完成日重复'),
    project: tr('Project and prerequisites','项目与前置任务'),
    seriesTiming: tr('Series timing','系列时间'),
    recurrenceAnchorDay: tr('Monthly anchor day', '每月基准日'),
    recurrenceOriginAt: tr('Original repeat time', '原重复时间'),
    availableAt: tr('Earliest start','最早可开始'),
    completedAt: tr('Completed', '完成时间'),
    generatedNextTaskID: tr('Next task ID', '下一项任务 ID'),
    deletedAt: tr('Moved to Trash', '移至回收站时间'),
    createdAt: tr('Created', '创建时间'),
    taskTitle: tr('Task title', '任务标题'),
    taskID: tr('Task ID', '任务 ID'),
    startedAt: tr('Started', '开始时间'),
    endedAt: tr('Ended', '结束时间'),
    durationSeconds: tr('Focus (seconds)', '专注秒数'),
    note: tr('Session note', '专注备注')
  };
  const valueText = (value,name) => {
    if (value == null) return '—';
    if (value === '') return tr('(empty)', '（空）');
    if (typeof value === 'boolean') return value ? tr('Yes','是') : tr('No','否');
    if (name === 'priority' && Object.hasOwn(priorityFilters,value)) return ui(priorityFilters[value]);
    return esc(typeof value === 'string' ? value : JSON.stringify(value));
  };
  function conflictView({here, incoming, field, groups}) {
    const choose = groups.length > 1
      ? `<div><button type="button" class="small" data-use="local">${tr('Use this device for all fields','本条全用本机')}</button>
        <button type="button" class="small" data-use="file">${tr('Use file for all fields','本条全用文件')}</button></div>`
      : groups[0].part === 'record'
        ? `<p>${tr('Trash, identity and focus conflicts require one whole record.','涉及回收站、记录身份或专注历史时，请保留同一来源的完整记录。')}</p>` : '';
    return `<div class="recordSummary" data-record-conflict>
      <strong>${field === 'tasks' ? tr('Task', '任务') : tr('Focus record', '专注记录')} · ${esc(here.id.slice(0, 8))}</strong>
      <div class="pair"><p>${local} · ${label(here)}</p><p>${remote} · ${label(incoming)}</p></div>
      ${choose}
      ${groups.map(({part,key,fields}) => `<section>
        <strong>${captions[part]}</strong>
        ${part === 'plan' ? `<p>${tr('Blocks, reminders, completion and successor links stay with the selected plan.',
          '时间块、提醒、完成状态和后继任务随同一份计划保留。')}</p>` : ''}
        ${fields.map(name => `<p>${name === part ? '' : '<b>' + esc(captions[name] ?? name) + '</b><br>'}
          ${local} · ${valueText(here[name],name)}<br>${remote} · ${valueText(incoming[name],name)}</p>`).join('')}
        <label>${tr('Keep', '保留')} · ${captions[part]}<select name="${esc(key)}" required>
          <option value="">${tr('Choose source', '选择来源')}</option>
          <option value="local">${local}</option><option value="file">${remote}</option>
        </select></label>
      </section>`).join('')}
    </div>`;
  }
  const rows = [...additions.tasks.map(row => ({row, field:'tasks'})),
    ...additions.focusSessions.map(row => ({row, field:'focusSessions'}))];
  const incoming = rows.map(({row,field}) => field + '-' + row.id);
  const taskCount = additions.tasks.length;
  const excludedRows = data => new Set(incoming.filter(id => !data.has(id)));
  const canUpdate = localOnly > 0 || conflicts.length > 0 || projectChanges.length > 0;
  const headerView = p => esc(p.name) + ' · ' + esc(projectClock(p.deadlineAt));
  const form = dialog(tr('Review merge', '核对合并内容'), `
    <div class="recordSummary"><strong>${esc(file.name)}</strong>
      <p id="mergeTotals" role="status"></p>
      <p id="historyWarning" class="isLate" role="alert" hidden></p>
      <p>${tr('Only here', '本机独有')} ${localOnly} · ${tr('Identical', '相同')} ${identical} · ${tr('Conflicts', '冲突')} ${conflicts.length + projectChanges.length}</p></div>
    ${projectChanges.map(change => `<section class="recordSummary">
      <strong>${tr('Project name and deadline','项目名称和交付时间')}</strong>
      <p>${tr('Applies to all members. Check task details and prerequisites separately.','所有成员使用同一来源。任务内容和前置关系仍可单独核对。')}</p>
      <p>${local} · ${headerView(change.here)}<br>${remote} · ${headerView(change.incoming)}</p>
      <label>${tr('Project source','项目来源')}<select name="${esc(change.key)}" required>
        <option value="">${tr('Choose source','选择来源')}</option>
        <option value="local">${local}</option><option value="file">${remote}</option>
      </select></label></section>`).join('')}
    ${incoming.length ? `<details open class="recordSummary"><summary>${tr('Only in this file', '仅文件中存在')} · ${incoming.length}</summary>
      <p>${tr('Choose tasks and focus records separately. Check records to add their time to reports.', '任务与专注记录分别选择。勾选的专注记录将计入报告。')}</p>
      <div><button type="button" class="small" id="mergeAll">${tr('Select all', '全选')}</button>
      <button type="button" class="small" id="mergeNone">${tr('Clear selection', '全不选')}</button></div>
      ${rows.map(({row,field},i) => `<label class="inline"><input type="checkbox" data-merge-row name="${incoming[i]}" ${field === 'tasks' ? 'checked' : ''}>
        <span>${label(row)}<br><small>${field === 'tasks' ? tr('Task created', '任务创建于') : tr('Focus', '专注')}
        · ${esc(recordLocal(row.startedAt ?? row.createdAt).replace('T',' '))}
        ${field === 'tasks' ? '' : ' · ' + recordDuration(row.durationSeconds)}</small>
        ${field === 'tasks' ? '' : '<small class="isLate" data-history-warning hidden></small>'}</span></label>`).join('')}</details>
      <p id="partialMerge" hidden>${tr('Partial merge only changes this device. The source file stays intact.', '部分合并仅更新本机，不会改写或替换源文件。')}</p>` : ''}
    <p>${tr('Only a Trash marker carries a deletion. Permanently removed records may return from another copy. Budgets and sample data stay separate.', '仅回收站标记会传递删除状态。永久删除的记录可能从另一份副本重新出现。预算和示例数据各自保留。')}</p>
    ${conflicts.map(conflictView).join('')}
    <section id="mergeMissing" class="recordSummary" hidden>
      <strong class="isLate">${tr('Task ← Missing prerequisite','任务 ← 缺失的前置任务')}</strong>
      <ul></ul>
      <button type="button" class="small" id="mergeInclude"></button>
      <label class="inline"><input type="checkbox" name="keepBlocked">${tr('Keep blocked and repair links later','确认保留阻塞状态，稍后修复前置关系')}</label>
    </section>
    ${canUpdate ? `<label class="inline"><input type="checkbox" name="share">${handle
        ? tr('Also update this shared file if needed. Save the original in Settings.', '如有本机变更，一并更新共享文件。原文件保存在设置中。')
        : tr('Download the merged JSON for the other device', '下载合并后的 JSON，用于另一端')}</label>` : ''}
    ${canUpdate && handle && state.sharedOriginal && state.sharedOriginal.source !== source ? `<div id="originalWarning" hidden>
      ${originalDetails(state.sharedOriginal)}
      <p>${tr('Only one original is kept. Download it before writing to', '本机仅保留一份原件，请先下载。此次回写文件为')} ${esc(file.name)}</p>
      <label class="inline"><input type="checkbox" name="replaceOriginal">${tr('Replace this saved original if the shared file is updated.', '若回写共享文件，允许替换此原件副本。')}</label>
    </div>` : ''}
    <p>${ui('The current workspace, including samples, will become your only recovery point in this browser.')}</p>`,
    tr('Merge', '合并'), async data => {
      const share = data.has('share');
      let committed = false;
      try {
        const excluded = excludedRows(data);
        const result = resolveFileMerge(state, preview, data, Boolean(handle && share), excluded,
          {name:file.name, replaceOriginal:data.has('replaceOriginal'), keepBlocked:data.has('keepBlocked')});
        if (result.updateFile && await handle.requestPermission({mode:'readwrite'}) !== 'granted') {
          error(tr('Write access denied. Clear the update option to merge locally.', '未获得写入权限。取消更新共享文件即可仅在本机合并。'));
          return false;
        }
        if (handle) await verifySharedFile(handle, source);
        else if (await readSharedFile(file) !== source) throw new Error('The shared file changed. Select it again and review the latest contents.');
        if (revision !== saved || (saved !== null && localStorage.getItem(storageKey) !== saved)) {
          throw new Error('The workspace changed. Review the shared file again.');
        }
        if (result.changed || result.updateFile) {
          if (!await change((deck, copy) => { Object.assign(copy, result.replacement); }, 'merge')) return false;
          committed = true;
          clearRecordUndo();
          navigate('today');
        }
        if (result.updateFile) {
          const committedRevision = saved;
          await updateSharedFile(handle, source, result.output,
            () => committedRevision === saved && localStorage.getItem(storageKey) === committedRevision);
        } else if (!handle && share && !excluded.size) download('TaskDeck-merged.json', result.output, 'application/json');
        toast(result.updateFile ? tr('Merged and updated the shared file.', '已合并并更新共享文件。') :
          result.changed ? tr('Merged. Restore the previous workspace in Settings.', '已合并。可在设置中恢复原工作区。') :
          tr('No changes on this device.', '本机内容无变化。'));
        return true;
      } catch (e) {
        if (committed) {
          dialog(tr('Check the shared file', '请检查共享文件'),
            `<p>${tr('Local data was saved. The shared file update could not be confirmed. Its previous contents are in Settings. Review again before retrying.', '本机数据已保存，无法确认共享文件是否更新。可在设置中下载原文件，重试前请重新核对。')}</p>`);
        } else if (e.taskTitle) {
          $('#formError').textContent = ui(e.message) + ' ' + e.taskTitle;
        } else error(e.name === 'Error' ? e.message : tr('Could not access this file. Select it again.', '无法访问文件，请重新选择。'));
        return false;
      }
    });
  offerOriginal(form,state.sharedOriginal);
  for (const button of form.querySelectorAll('[data-use]')) {
    button.onclick = () => {
      const record = button.closest('[data-record-conflict]');
      for (const select of record.querySelectorAll('select')) select.value = button.dataset.use;
      updateTotals();
    };
  }
  const inputs = [...form.querySelectorAll('[data-merge-row]')];
  const warningLabels = [...form.querySelectorAll('[data-history-warning]')];
  const updateTotals = event => {
    if (event?.target !== form.elements.keepBlocked) form.elements.keepBlocked.checked = false;
    const data = new FormData(form);
    const {missing,include} = reviewMergeProjects(state, preview, data, excludedRows(data));
    const section = form.querySelector('#mergeMissing');
    section.hidden = !missing.length;
    section.querySelector('ul').innerHTML = missing.slice(0,10).map(item =>
      `<li>${esc(item.task)} ← ${esc(item.prior)}</li>`).join('') +
      (missing.length > 10 ? `<li>+${missing.length-10}</li>` : '');
    const add = form.querySelector('#mergeInclude');
    add.hidden = !include.size;
    add.textContent = tr('Include prerequisites', '补选前置任务') + ' · ' + include.size;
    add.onclick = () => {
      for (const id of include) form.elements.namedItem('tasks-' + id).checked = true;
      updateTotals();
    };
    const warnings = mergeHistoryWarnings(state, preview, data);
    const warningText = warning => (warning.duplicate ? tr('Possible duplicate','疑似重复') : tr('Time overlap','时段重叠')) +
      tr(' · Local ', ' · 本机 ') + warning.local.taskTitle + ' · ' + recordLocal(warning.local.startedAt).replace('T',' ');
    warningLabels.forEach((element,i) => {
      const warning = warnings.get(additions.focusSessions[i].id);
      element.hidden = !warning;
      element.textContent = warning ? ' · ' + warningText(warning) : '';
    });
    const blocked = [...warnings.values()].find(warning => warning.replacing || data.has('focusSessions-' + warning.incoming.id));
    const problem = form.querySelector('#historyWarning');
    problem.hidden = !blocked;
    problem.textContent = blocked ? blocked.incoming.taskTitle + ' · ' + warningText(blocked) +
      tr('. Deselect it or keep the local record.', '。请取消选择或改用本机记录。') : '';
    form.querySelector('button[type="submit"]').disabled = Boolean(blocked || (missing.length && !data.has('keepBlocked')));
    let tasks = 0, sessions = 0, seconds = 0;
    inputs.forEach((input, i) => {
      if (!input.checked) return;
      if (i < taskCount) tasks++;
      else { sessions++; seconds += rows[i].row.durationSeconds; }
    });
    form.querySelector('#mergeTotals').textContent =
      tr('New tasks', '新增任务') + ' +' + tasks + ' · ' + tr('New focus records', '新增专注记录') + ' +' + sessions + ' · +' + recordDuration(seconds);
    const partial = tasks + sessions < inputs.length;
    if (inputs.length) form.querySelector('#partialMerge').hidden = !partial;
    const share = form.elements.share;
    if (share) {
      if (partial) share.checked = false;
      share.disabled = partial;
      const warning = form.querySelector('#originalWarning');
      if (warning) {
        warning.hidden = !share.checked;
        if (warning.hidden) form.elements.replaceOriginal.checked = false;
      }
    }
  };
  form.addEventListener('change', updateTotals);
  if (inputs.length) {
    for (const [id, selected] of [['#mergeAll',true], ['#mergeNone',false]]) {
      form.querySelector(id).onclick = () => {
        for (const input of inputs) input.checked = selected;
        updateTotals();
      };
    }
  }
  updateTotals();
  form.querySelector('footer [data-action=close]').focus();
}

$('#pasteTasks').onclick = () => captureDialog();
quickField.addEventListener('paste',event=>{
  const lines = event.clipboardData?.getData('text/plain');
  if (!lines || !/[\r\n\u0085\u2028\u2029]/u.test(lines.trim()) || composing) return;
  event.preventDefault();
  captureDialog(lines);
});

function captureDialog(seed = '') {
  const sources = state.deck.tasks.filter(task=>!task.deletedAt);
  let preview;
  const form = dialog(ui('Paste tasks'),`
    <div id="captureInput">
      <label>${tr('Add from','录入方式')}
        <select name="source">
          <option value="">${tr('Text · One task per line','粘贴文本 · 一行一项')}</option>
          <optgroup label="${tr('Copy a task into Inbox','复制任务到收件箱')}">
            ${sources.map(t=>option(t.id,t.title+' · '+(t.direction||ui('Uncategorized')),'')).join('')}
          </optgroup>
        </select>
      </label>
      <label id="captureLines">${tr('Up to 100 lines · Undated tasks go to Inbox','最多 100 行 · 没有时间的任务存入收件箱')}
        <textarea name="lines" rows="7" autofocus></textarea>
      </label>
      <label id="captureName" hidden>${tr('New title, or blank for original','新标题，留空保留原名')}
        <input name="copyTitle" autocomplete="off">
        <small>${tr('Copy notes, estimate, direction, priority and unchecked steps. Dates, reminders and timers stay behind.',
        '复制备注、估时、方向、优先级和未勾选的步骤。不带日期、提醒或计时。')}</small>
      </label>
    </div>
    <div id="captureSelect" hidden>
      <button type="button" class="small" id="captureAll">${tr('Select all','全选')}</button>
      <button type="button" class="small" id="captureSkip">${tr('Skip matches','跳过重复项')}</button>
    </div>
    <div id="captureRows" class="batchRows" hidden></div>
    <p>${tr('Only the latest batch can be undone in this tab, before editing, tracking or reloading.',
      '仅可在当前标签页撤销最近一批。请在编辑、计时或刷新之前撤销。')}</p>`,
    tr('Preview','预览'), async data => {
      if (pendingRefresh) { error(draftWarning); return false; }
      if (preview) {
        let receipt;
        const ok = await change(deck=>{ receipt = applyCapture(deck,preview,data.getAll('include')); });
        if (!ok) return false;
        captureReceipt = receipt;
        scheduleUndo = null;
        $('#undoCapture').hidden = false;
        toast(tr(`Added ${receipt.length} tasks. Undated tasks are in Inbox.`,`已添加 ${receipt.length} 项任务，没有时间的任务在收件箱内。`));
        return true;
      }
      const templateID = data.get('source');
      try {
        preview = previewCapture(state.deck,data.get(templateID?'copyTitle':'lines'),{templateID,direction});
        rows.innerHTML = preview.rows.map(({task,duplicate,sameTitle})=>{
          const fields = [
            task.dueAt ? dayKey(task.dueAt)+' '+time(task.dueAt) : ui('Inbox'),
            minutes(task.estimatedMinutes),task.direction || ui('Uncategorized'),ui(task.priority),
            task.recurrence !== 'none' && ui(task.recurrence[0].toUpperCase()+task.recurrence.slice(1)),
            task.availableAt && tr('Earliest start ','最早可开始 ')+dayKey(task.availableAt)+' '+time(task.availableAt),
            task.deadlineDay && ui('Deadline')+' '+task.deadlineDay,
            task.reminderAt && ui('Reminder')+' '+dayKey(task.reminderAt)+' '+time(task.reminderAt),
            !!task.subtasks.length && tr(task.subtasks.length+' steps',task.subtasks.length+' 个步骤')
          ].filter(Boolean);
          return `<label class="inline">
            <input type="checkbox" name="include" value="${task.id}" ${!duplicate||preview.usesTemplate?'checked':''}>
            <span><strong>${esc(task.title)}</strong>
              <span>${esc(fields.join(' · '))}</span>
              ${duplicate?`<span class="isLate">${tr('Match · Same title and details','重复 · 标题和任务详情相同')}</span>`:
                sameTitle?`<span>${tr('Same title · Different details','同名 · 任务详情不同')}</span>`:''}
            </span>
          </label>`;
        }).join('');
        rows.scrollTop = 0;
        update();
      } catch(err) { preview = undefined; error(err.message); }
      return false;
    },`<button type="button" class="small" id="captureBack" hidden>${tr('Back','返回')}</button>`);
  const {lines,source,copyTitle} = form.elements;
  const submit = form.querySelector('[type=submit]');
  const rows = $('#captureRows');
  lines.value = seed;
  function update() {
    const copying = !!source.value;
    $('#formError').textContent = '';
    $('#captureLines').hidden = copying;
    $('#captureName').hidden = !copying;
    $('#captureInput').hidden = !!preview;
    rows.hidden = $('#captureBack').hidden = !preview;
    $('#captureSelect').hidden = !preview || preview.usesTemplate || !preview.rows.some(row=>row.duplicate);
    const selected = rows.querySelectorAll('input:checked').length;
    submit.disabled = preview ? !selected : !copying && !lines.value.trim();
    submit.textContent = preview ? tr(`Add ${selected} tasks`,`添加 ${selected} 项`) : tr('Preview','预览');
  }
  $('#captureBack').onclick = () => {
    preview = undefined;
    rows.replaceChildren();
    update();
    (source.value ? copyTitle : lines).focus();
  };
  $('#captureAll').onclick = () => {
    for (const input of rows.querySelectorAll('input')) input.checked = true;
    update();
  };
  $('#captureSkip').onclick = () => {
    rows.querySelectorAll('input').forEach((input,i) => {
      if (preview.rows[i].duplicate) input.checked = false;
    });
    update();
  };
  rows.onchange = update;
  source.onchange = update;
  lines.oninput = update;
  update();
}

$('#undoCapture').onclick = () => {
  const receipt = captureReceipt;
  if (!receipt) return;
  dialog(ui('Undo last batch'), `<p>${tr(`Move all ${receipt.length} tasks to Trash? Edited or tracked tasks protect the whole batch.`,
    `将上批 ${receipt.length} 项任务移到回收站？已编辑或计时的条目会阻止整批撤销。`)}</p>`,ui('Move to Trash'),async()=>{
      if (pendingRefresh || receipt !== captureReceipt) { error(draftWarning); return false; }
      const ok = await change(deck=>undoCapture(deck,receipt));
      if (ok) {
        captureReceipt = null;
        $('#undoCapture').hidden = true;
        toast(ui('Moved to Trash'));
      }
      return ok;
    });
};

function projectClock(stamp) {
  const local = recordLocal(stamp);
  return local.slice(0,16).replace('T',' ') + (local.endsWith(':00') ? '' : local.slice(16));
}

function projectError(message) {
  error(message);
  $('#formError')?.scrollIntoView({block:'nearest'});
}

function projectCapacity(list, group, hours) {
  const title = tr('Project capacity','多项目负荷');
  const form = dialog(title,`<section class="projectPanel">
    <p>${tr('Select commitments to compare. Only their movable future blocks are reconsidered. Other bookings stay reserved. Previews keep your calendar unchanged.',
      '勾选本次一起试排的承诺。只重排所选项目的未来可移动时段，保留其他占用。试排不会改动日程。')}</p>
    <div class="projectRows">${list.map(p=>`<div class="projectStep">
      <label class="inline"><input type="checkbox" name="commitment" value="${esc(p.id)}" checked>${esc(p.name)}</label>
      <time>${projectClock(p.deadlineAt)}</time></div>`).join('')}</div>
    <label>${tr('First project','优先项目')}<select name="priority"><option value="">${tr('Automatic','自动')}</option>
      ${list.map(p=>`<option value="${esc(p.id)}">${esc(p.name)}</option>`).join('')}</select></label>
    <p>${tr('Select at least two projects. The gap totals the work remaining at each deadline.',
      '至少选择两个项目。缺口为各项目到期时未排完的工时之和。')} ${reviewScope()}</p>
    <div class="projectActions">
      <button type="button" class="small" id="loadBack">${tr('Back','返回')}</button>
      <button type="submit" class="primary">${tr('Compare orders','比较顺序')}</button>
    </div>
    <div class="projectChoices" id="loadResults" aria-live="polite"></div>
  </section>`,null,data=>{
    if (pendingRefresh) return projectError(draftWarning);
    const selected = data.getAll('commitment');
    const output = $('#loadResults');
    output.replaceChildren();
    $('#formError').textContent = '';
    if (selected.length < 2) return projectError(tr('Select at least two projects.','请至少选择两个项目。'));
    const [start,end,rules] = hours;
    const plans = compareProjectLoad(state.deck,selected,new Date(),start,end,calendarIntervals,rules,currentFocusEnd(),data.get('priority')||null);
    if (!plans.length) return projectError(draftWarning);
    const reasons = {
      blocked:tr('Check prerequisites.','请检查前置任务。'),
      estimate:tr('Update work left.','请更新剩余工时。'),
      active:tr('Finish the project timer first.','请先结束项目计时。'),
      locked:tr('Review locked and ongoing blocks.','请检查固定和进行中的时段。'),
      review:tr('Check earlier blocks and focus time.','请核对已排时段和专注记录。'),
      bounds:tr('Check the 14-day horizon.','请检查 14 天试排范围。')
    };
    output.innerHTML = plans.map((result,i)=>{
      const heading = i ? tr('B · Alternative order','B · 调整先后') : tr('A · Deadline order','A · 按交付时间');
      const failure = reasons[result.reason] || tr('No complete plan found. Review your hours or deadline.','没有找到完整方案，请检查时段或期限。');
      if (result.failed) return `<article><h3>${heading}</h3><strong class="projectLate">${esc(result.failed.name)}</strong><p>${failure}</p></article>`;
      const gap = result.shortage;
      return `<article><h3>${heading}</h3><strong class="${gap?'projectLate':'projectStatus'}">
        ${gap?tr('Total gap ','合计缺 ')+minutes(gap):tr('All on time','全部按时')}</strong>
        <ol class="projectRows">${result.rows.map(row=>`<li class="projectBlock">
          <strong>${esc(row.project.name)}</strong>
          <time>${tr('Due ','交付 ')}${projectClock(row.project.deadlineAt)}</time>
          <time>${tr('Finish ','预计 ')}${projectClock(row.finish)}</time>
          ${row.shortage?`<small class="projectLate">${tr('Gap ','到期还差 ')}${minutes(row.shortage)}</small>`:''}
        </li>`).join('')}</ol></article>`;
    }).join('');
    const stamp = document.createElement('small');
    stamp.textContent = tr(`Tried ${plans[0].attempts} orders · deadline order and best alternative found · `,`已试 ${plans[0].attempts} 种顺序 · 按交期对照所试备选中缺口最小的一种 · `) + tr('Compared at ','比较时间 ')+projectClock(new Date().toISOString());
    stamp.style.gridColumn = '1 / -1';
    output.prepend(stamp);
    output.scrollIntoView({block:'nearest'});
  });
  form.onchange = () => {
    const choices = new FormData(form).getAll('commitment'), picker = form.elements.priority;
    for (const o of picker.options) o.disabled = !!o.value && !choices.includes(o.value);
    if (!choices.includes(picker.value)) picker.value = '';
    $('#loadResults').replaceChildren(); $('#formError').textContent = ''; };
  $('#loadBack').onclick = () => openProjects(group.id,hours);
}

function projectTasks(id) {
  const samples = new Set(state.samples);
  return state.deck.tasks.filter(t => !t.deletedAt && !samples.has(t.id) && t.recurrence === 'none'
    && (!t.project || t.project.id === id));
}

function projectHours() {
  const read = key => { try { return JSON.parse(localStorage.getItem(key)); } catch { return null; } };
  const range = read('taskdeck.hours.v1');
  const saved = read('taskdeck.smart.v2');
  const valid = n => Number.isInteger(n) && n >= 0 && n <= 1440 && n%15 === 0;
  const [start,end] = Array.isArray(range) && range.length === 2 && range.every(valid) && range[0] < range[1]
    ? range : [540,1080];
  let workHours = read('taskdeck.workHours.v1');
  try { parseWorkHours(workHours); } catch { workHours = defaultWorkHours(); }
  const lunch = saved?.lunch === true && valid(saved.lunchStart) && valid(saved.lunchEnd) && saved.lunchStart < saved.lunchEnd;
  return [start,end,{workHours,weekdaysOnly:saved?.weekdaysOnly === true,lunch,
    lunchStart:lunch ? saved.lunchStart : 720,lunchEnd:lunch ? saved.lunchEnd : 780,split:true,minimum:15}];
}

const projectClockMinute = n => pad(Math.floor(n/60))+':'+pad(n%60);

function projectHoursSummary(rules) {
  const details = rules.override
    ? [tr('This preview uses daily hours, including weekends and lunch','仅本次使用每日时段，含周末，无午休')]
    : [tr('Local defaults with weekday overrides','本机默认时段，按星期设置优先')];
  if (rules.weekdaysOnly) details.push(tr('Weekends off by default','默认周末休息'));
  if (rules.lunch) details.push(tr('Lunch ','午休 ') + projectClockMinute(rules.lunchStart)+'–'+projectClockMinute(rules.lunchEnd));
  details.push(minutes(rules.workHours.buffer)+tr(' after events','会后缓冲'));
  return details.join(' · ');
}

function readProjectHours(form,hours) {
  const fields = form.elements;
  if (!fields.projectFrom) return hours;
  const base = projectHours();
  const override = !fields.useWorkHours.checked;
  const start = override ? Number(fields.projectFrom.value) : base[0];
  const end = override ? Number(fields.projectTo.value) : base[1];
  if (start >= end) throw new Error(tr('Choose an end later on the same day.','结束时间须晚于当天的开始时间。'));
  const minimum = Number(fields.projectMinimum.value);
  const rules = base[2];
  if (override) {
    rules.weekdaysOnly = rules.lunch = false;
    rules.workHours.days = defaultWorkHours().days;
  }
  return [start,end,{...rules,override,split:minimum > 0,minimum:minimum || 15}];
}

function openProjects(id = null, hours = projectHours(), status = '') {
  if (pendingRefresh) return projectError(draftWarning);
  const groups = new Map();
  for (const task of state.deck.tasks) {
    if (!task.project || task.deletedAt || state.samples.includes(task.id)) continue;
    const key = task.project.id;
    if (!groups.has(key)) groups.set(key,{...task.project,tasks:[]});
    groups.get(key).tasks.push(task);
  }
  const list = [...groups.values()].sort((a,b) => a.deadlineAt.localeCompare(b.deadlineAt));
  const group = groups.get(id) || list[0];
  const heading = tr('Projects','项目');
  const create = `<button type="button" class="secondary" id="newProject">${icon('plus')}${tr('New project','新建项目')}</button>`;
  if (!group) {
    const eligible = projectTasks(null).length;
    dialog(heading,`<section class="projectBlank projectPanel">
      ${icon('projects')}<h2>${tr('Will it fit before the deadline?','交付前还排得下吗？')}</h2>
      <p>${tr('Group your own one-time tasks, set their order and compare schedules before making changes.',
        '把自己的单次任务加入项目，设置先后顺序，再比较不同的交付方案。')}</p>
      ${eligible ? create : `<p>${tr('Add a personal task to begin. Sample tasks stay outside projects.','先添加一项个人任务。示例任务不参与项目。')}</p>
        <button type="button" class="primary" data-action="new">${icon('plus')}${ui('Add task')}</button>`}
      </section>`);
    if (eligible) $('#newProject').onclick = () => editProject(null,hours);
    return;
  }

  const openCommitments = list.filter(p => p.tasks.some(t => !t.completedAt));
  const remaining = group.tasks.filter(t => !t.completedAt);
  const done = group.tasks.length - remaining.length;
  const byID = new Map(group.tasks.map(t=>[t.id,t]));
  const rows = group.tasks.map(task => {
    const blocked = projectBlocked(task, state.deck.tasks);
    const needs = task.project.requires.filter(key => !byID.get(key)?.completedAt);
    const stateText = task.completedAt ? tr('Done','已完成') : blocked
      ? tr('Waiting for ','等待 ') + needs.map(key => byID.get(key)?.title || tr('Missing task','缺少前置任务')).join(' · ')
      : isWaiting(task) ? tr('From ','最早 ') + projectClock(task.availableAt) : tr('Ready','可开始');
    const order = task.completedAt ? 3 : blocked ? 2 : isWaiting(task) ? 1 : 0;
    return {order,html:`<li class="projectStep" data-state="${order}">
      ${icon(['arrow','clock','steps','completed'][order])}<div><strong>${esc(task.title)}</strong>
      <small>${esc(stateText)}${task.scheduleLocked ? tr(' · Locked',' · 已固定') : ''}</small></div>
      <time>${task.dueAt ? projectClock(task.dueAt) : minutes(task.estimatedMinutes)}</time></li>`};
  }).sort((a,b)=>a.order-b.order);
  const hoursField = (label,key,value) => `<label>${label}<select name="${key}">
    ${Array.from({length:96},(_,i)=>(i+(key==='projectTo' ? 1:0))*15)
      .map(n=>option(n,projectClockMinute(n),value)).join('')}</select></label>`;
  const rule = hours[2];
  const minimum = rule.split ? rule.minimum : 0;
  const form = dialog(heading,`<section class="projectPanel">
      <div class="projectActions"><select id="projectPick" aria-label="${tr('Select project','选择项目')}">
        ${list.map(p=>option(p.id,p.name,group.id)).join('')}</select>${create}
        <button type="button" class="small" id="editProject">${icon('edit')}${tr('Edit','编辑')}</button>
        <button type="button" class="small" id="copyProject">${tr('Use as template','以此项目新建')}</button>
      </div>
      ${status ? `<p class="projectStatus" role="status">${esc(status)}</p>` : ''}
      <div class="projectMeta"><span>${tr('Due','交付')} <time>${projectClock(group.deadlineAt)}</time></span>
        <span>${done} / ${group.tasks.length} ${tr('done','完成')}</span></div>
      <progress max="${group.tasks.length}" value="${done}" aria-label="${tr('Progress','进度')}"></progress>
      ${openCommitments.length >= 2 ? `<button type="button" class="small" id="reviewCapacity">${tr('Check project capacity','检查多项目负荷')}</button>` : ''}
      <ul class="projectRows">${rows.map(r=>r.html).join('')}</ul>
      ${remaining.length ? `<div class="projectBasics">
        <label class="inline"><input type="checkbox" name="useWorkHours" ${rule.override?'':'checked'}>
          ${tr('Use work hours','沿用智能排期')}</label>
        <label>${tr('Split','分段')}<select name="projectMinimum">
          ${option(0,tr('Keep each task together','每项连续完成'),minimum)}
          ${[15,30,45,60,90,120].map(n=>option(n,tr('At least ','每段至少 ')+minutes(n),minimum)).join('')}
        </select></label>
      </div><div class="projectHours">
        ${hoursField(tr('Start','开始'),'projectFrom',hours[0])}
        ${hoursField(tr('End','结束'),'projectTo',hours[1])}
        <button type="submit" class="primary">${tr('Preview plans','试排项目')} ${icon('arrow')}</button>
      </div><p>${tr('Next 14 days','未来 14 天')} · <span id="projectRule"></span> · ${reviewScope()}</p>` : `<p>${tr('All steps complete.','所有步骤已完成。')}</p>`}
      ${deliveryUndo?.id === group.id ? `<button type="button" class="small" id="undoDelivery">${tr('Undo last project plan','撤销上次项目排期')}</button>` : ''}
    </section>`,null,data => {
      if (!remaining.length) return;
      if (pendingRefresh) return projectError(draftWarning);
      try {
        const selected = readProjectHours(form,hours);
        const [start,end,rules] = selected;
        const preview = previewDelivery(state.deck,group.id,start,end,calendarIntervals,currentFocusEnd(),new Date(),rules);
        preview.hoursSnapshot = JSON.stringify(projectHours());
        showDelivery(group,selected,preview);
      } catch (err) { projectError(err.message); }
    });
  if (remaining.length) {
    const {useWorkHours,projectFrom,projectTo} = form.elements;
    const reflect = () => {
      projectFrom.disabled = projectTo.disabled = useWorkHours.checked;
      if (useWorkHours.checked) {
        const [start,end] = projectHours();
        projectFrom.value=start;
        projectTo.value=end;
      }
      try { $('#projectRule').textContent = projectHoursSummary(readProjectHours(form,hours)[2]); }
      catch (err) { $('#projectRule').textContent = err.message; }
    };
    useWorkHours.onchange = projectFrom.onchange = projectTo.onchange = reflect;
    reflect();
  }
  $('#copyProject').onclick = () => openProjectCopy(group,hours);
  $('#projectPick').onchange = e => openProjects(e.target.value,hours);
  $('#newProject').onclick = () => editProject(null,hours);
  $('#editProject').onclick = () => editProject(group,hours);
  const capacity = $('#reviewCapacity');
  if (capacity) capacity.onclick = () => {
    if (pendingRefresh) return projectError(draftWarning);
    try { projectCapacity(openCommitments,group,remaining.length ? readProjectHours(form,hours) : hours); }
    catch (err) { projectError(err.message); }
  };
  const undoButton = $('#undoDelivery');
  if (undoButton) undoButton.onclick = async () => {
    if (pendingRefresh || deliveryUndo?.id !== group.id) return projectError(draftWarning);
    form.inert = true;
    try {
      const receipt = deliveryUndo.value;
      if (await change(deck => undoDelivery(deck,receipt,calendarIntervals,currentFocusEnd()))) {
        deliveryUndo = null;
        if (modal.open && form.isConnected) openProjects(group.id,hours,tr('Restored the previous plan.','已恢复原计划。'));
      }
    } finally { form.inert = false; }
  };
}

function openProjectCopy(group,hours) {
  if (pendingRefresh) return projectError(draftWarning);
  const expected = structuredClone(state.deck.tasks);
  const ids = new Set(group.tasks.map(task=>task.id));
  const missing = group.tasks.some(task=>task.project.requires.some(key=>!ids.has(key)));
  const form = dialog(tr('Use as template','以此项目新建'),`<section class="projectPanel">
      <strong>${esc(group.name)} · ${ids.size} ${tr('tasks','项任务')}</strong>
      <p>${tr('Copy tasks, checklists, estimates and internal links. Task deadlines shift with the delivery date. Bookings, reminders, earliest starts and history stay behind.',
        '复制任务、清单、估时和项目内依赖，按新交付日期平移各任务截止日。排期、提醒、最早开始时间和历史记录不复制。')}</p>
      <div class="projectBasics">
        <label>${tr('New project name','新项目名称')}<input name="projectName" maxlength="120" required autofocus autocomplete="off"></label>
        <label>${tr('Deliver by','交付时间')}<input name="projectDeadline" type="datetime-local" step="1" required
          value="${recordLocal(dateAt(2,17))}" min="1583-01-01T00:00" max="9999-12-31T23:59:59"></label>
      </div>
      ${missing ? `<label class="inline"><input type="checkbox" required name="omitMissing">
        ${tr('I agree to omit missing or external prerequisites','我同意省略项目外或已缺失的前置任务')}</label>` : ''}
    </section>`,tr('Create project','新建项目'),async data=>{
      if (pendingRefresh || expected.some(t=>!t.deletedAt && t.project?.id === group.id && !ids.has(t.id))) {
        return projectError(draftWarning);
      }
      let deadlineAt;
      try { deadlineAt = inputInstant(data.get('projectDeadline')); }
      catch (err) { return projectError(err.message); }
      let id;
      const ok = await change(deck=>{
        id = copyProject(deck,{source:group.id,name:data.get('projectName'),deadlineAt,
          omitMissing:data.has('omitMissing')},expected);
      });
      if (ok) {
        deliveryUndo = null;
        if (form.isConnected && modal.open) openProjects(id,hours,tr('Project created. Ready to preview.','新项目已创建，可开始试排。'));
      }
    },`<button type="button" id="backProjects" class="small">${tr('Back','返回')}</button>`);
  $('#backProjects').onclick = () => openProjects(group.id,hours);
}

function editProject(group,hours) {
  if (pendingRefresh) return projectError(draftWarning);
  const id = group?.id ?? null;
  const expected = structuredClone(state.deck.tasks);
  const tasks = projectTasks(id).sort((a,b) => Number(!!b.project)-Number(!!a.project) || Number(!!a.completedAt)-Number(!!b.completedAt));
  const selected = new Set(group?.tasks.map(task=>task.id) || []);
  const requirements = new Map(tasks.map(t=>[t.id,new Set(t.project?.requires ?? [])]));
  const title = group ? tr('Edit project','编辑项目') : tr('New project','新建项目');
  const date = recordLocal(group?.deadlineAt ?? dateAt(2,17));
  const form = dialog(title,`<section class="projectPanel">
      <div class="projectBasics">
        <label>${tr('Project name','项目名称')}<input name="projectName" maxlength="120" required autofocus autocomplete="off"
          value="${esc(group?.name)}" placeholder="${tr('Example · Release notes','例如 · 发布说明')}"></label>
        <label>${tr('Delivery deadline','交付时间')}<input name="projectDeadline" type="datetime-local" step="1" required
          value="${date}" min="1583-01-01T00:00" max="9999-12-31T23:59:59"></label>
      </div>
      <p>${tr('Select personal one-time tasks. Each step waits for all its prerequisites. Removing a task here keeps it in your lists.',
        '选择自己的单次任务。每一步需等所有前置任务完成后才解锁。从项目中移除任务会保留原任务。')}</p>
      <div class="projectActions"><input type="search" id="projectSearch" aria-label="${tr('Filter tasks','筛选任务')}" placeholder="${tr('Filter tasks','筛选任务')}">
        <output id="memberCount"></output></div>
      <details id="chainProject" hidden>
        <summary>${tr('Link in list order','按列表串联')}</summary>
        <p id="chainPreview"></p>
        <p>${tr('Each task will wait for the previous one. Replaces all draft links when you save.',
          '每项等待上一项完成，替换当前草稿中的所有前置关系。保存项目后生效。')}</p>
        <button type="button" id="linkProject" class="small">${tr('Link tasks','串联')}</button>
      </details>
      <div class="projectRows" id="projectMembers"></div>
      ${group ? `<details class="projectRemove"><summary>${tr('Dissolve project','解散项目')}</summary>
        <p>${tr('Remove the project and its dependencies? Tasks, schedules and records stay intact.',
          '移除项目和前置关系？任务、计划和记录将保留。')}</p>
        <button type="button" id="removeProject" class="danger small">${tr('Confirm dissolution','确认解散')}</button></details>` : ''}
    </section>`,tr('Save project','保存项目'),async data=>{
      if (pendingRefresh) return projectError(draftWarning);
      if (!selected.size) return projectError(tr('Select at least one personal task.','请至少选择一项个人任务。'));
      const members = {};
      for (const key of selected) {
        members[key] = [...requirements.get(key)];
        if (members[key].some(prior => !selected.has(prior))) {
          return projectError(tr('A prerequisite is missing. Add it back or remove the link explicitly.',
            '缺少前置任务。请重新加入该任务，或在前置设置中明确移除这条关联。'));
        }
      }
      let deadlineAt;
      try {
        const stamp = data.get('projectDeadline');
        deadlineAt = group && (stamp.length === 16 ? stamp+':00' : stamp) === date ? group.deadlineAt : inputInstant(stamp);
      } catch (err) { return projectError(err.message); }
      let savedID;
      const ok = await change(deck => {
        savedID = saveProject(deck,{id,name:data.get('projectName').trim(),deadlineAt,members},expected);
      });
      if (ok) {
        deliveryUndo = null;
        if (form.isConnected && modal.open) openProjects(savedID,hours,tr('Project saved.','已保存项目。'));
      }
    },`<button type="button" id="backProjects" class="small">${tr('Back','返回')}</button>`);
  $('#backProjects').onclick = () => openProjects(id,hours);
  if (group) $('#removeProject').onclick = async () => {
    if (pendingRefresh) return projectError(draftWarning);
    form.inert = true;
    try {
      if (await change(deck => { saveProject(deck,{id,name:group.name,deadlineAt:group.deadlineAt,members:{}},expected); })) {
        deliveryUndo = null;
        if (modal.open && form.isConnected) openProjects(null,hours,tr('Project dissolved.','已解散项目。'));
      }
    } finally { form.inert = false; }
  };

  const host = $('#projectMembers'), search = $('#projectSearch');
  const chain = $('#chainProject');
  const ordered = () => tasks.filter(t=>selected.has(t.id));
  $('#linkProject').onclick = () => {
    for (const [key,links] of projectChain(ordered().map(t=>t.id))) requirements.set(key,links);
    search.value = '';
    editing = '';
    paint();
    chain.querySelector('summary').focus();
  };
  let editing = '';
  function paint(focusSelector) {
    const q = search.value.trim().toLocaleLowerCase();
    const visible = tasks.filter(t=>t.title.toLocaleLowerCase().includes(q));
    const members = ordered();
    chain.hidden = !!q || members.length < 2;
    chain.open = false;
    $('#chainPreview').textContent = members.slice(0,4).map(t=>t.title).join(' → ') + (members.length > 4 ? ' …' : '');
    $('#memberCount').textContent = tr(`${selected.size} selected`,`已选 ${selected.size} 项`);
    const oldScroll = host.scrollTop;
    host.innerHTML = visible.map(task=>{
      const included = selected.has(task.id);
      const requires = requirements.get(task.id);
      const missing = [...requires].filter(key=>!selected.has(key));
      const open = editing === task.id && included;
      const choices = open ? tasks.filter(t=>t.id !== task.id && selected.has(t.id)) : [];
      return `<div class="projectMember">
        <div class="projectActions"><label class="inline"><input type="checkbox" data-member="${task.id}" ${included?'checked':''}>
          <span>${esc(task.title)}<small>${esc(task.direction || ui('Uncategorized'))} · ${task.completedAt ? tr('Done','已完成') : minutes(task.estimatedMinutes)}</small></span></label>
          ${included ? `<button type="button" class="small ${missing.length?'danger':''}" aria-expanded="${open}" data-priors="${task.id}" aria-controls="priors-${task.id}">
            ${missing.length ? tr('Missing link','缺少前置') : tr('Requires','前置任务')} · ${requires.size}${icon('down')}</button>` : ''}</div>
        <div class="projectPrerequisites" id="priors-${task.id}" ${open?'':'hidden'}>
          ${open ? choices.map(t=>`<label class="inline"><input type="checkbox" data-requires="${t.id}" ${requires.has(t.id)?'checked':''}>${esc(t.title)}</label>`).join('') +
            missing.map(key=>`<label class="inline danger"><input type="checkbox" data-requires="${esc(key)}" checked>${tr('Missing · uncheck to unlink','前置缺失，取消勾选可解除关联')} · ${esc(tasks.find(t=>t.id===key)?.title ?? key.slice(0,8))}</label>`).join('') +
            (!choices.length && !missing.length ? `<p>${tr('Select another task first.','请先选择另一项任务。')}</p>` : '') : ''}
        </div>
      </div>`;
    }).join('') || `<p>${tr('No matching personal tasks.','没有匹配的个人任务。')}</p>`;
    host.scrollTop = oldScroll;
    if (focusSelector) host.querySelector(focusSelector)?.focus({preventScroll:true});
  }
  search.oninput = () => paint();
  host.onchange = event => {
    const {member,requires} = event.target.dataset;
    const groupSet = member ? selected : requirements.get(editing);
    if (!groupSet || !(member || requires)) return;
    if (event.target.checked) groupSet.add(member || requires);
    else groupSet.delete(member || requires);
    paint(member ? `[data-member="${member}"]` : `[data-requires="${requires}"]`);
  };
  host.onclick = event => {
    const key = event.target.closest('[data-priors]')?.dataset.priors;
    if (!key) return;
    editing = key === editing ? '' : key;
    paint(`[data-priors="${key}"]`);
  };
  paint();
}

function showDelivery(group,hours,preview,selectedIndex=null) {
  if (pendingRefresh) return projectError(draftWarning);
  const reviewing = selectedIndex !== null;
  const descriptions = {
    blocked:tr('Repair missing or circular prerequisites in Edit project.', '请在编辑项目中修复缺失或循环的前置关系。'),
    estimate:tr('An open task has used its estimate. Update its work left first.','有未完成任务已用完估时，请先更新剩余工时。'),
    active:tr('Finish the active project timer before planning.','请先结束此项目正在进行的计时。'),
    review:tr('Review earlier blocks, tracked time and prerequisites. Missed or untracked time is never counted as done.',
      '请核对已排时段、专注记录和前置任务。漏计或未做的时段不会自动算作完成。'),
    locked:tr('A locked or ongoing block cannot fit. Review the bookings and daily hours.','已固定或进行中的任务段无法安排，请检查原计划和每天的可用时段。'),
    bounds:tr('Use a deadline within 14 days and up to 128 unfinished steps.','交付时间应在未来 14 天内，未完成任务最多 128 项。'),
    capacity:tr('No full plan found. Check busy times, earliest starts, locks and individual deadlines.','未找到完整方案。请检查忙时、最早开始时间、固定安排和各任务截止日。')
  };
  const cards = preview.options.map((choice,i)=>{
    if (reviewing && selectedIndex !== i) return '';
    const code = i ? 'B' : 'A';
    const moved = choice.moved && taskByID(choice.moved);
    const title = `<h3><b>${code}</b>${moved ? tr('Move one task','调整一项任务') : tr('Keep other tasks','保留其他安排')}</h3>`;
    if (choice.reason || !choice.finish) return `<article>${title}<p class="projectLate">${descriptions[choice.reason] || descriptions.capacity}</p></article>`;
    const delta = Date.parse(choice.finish) - Date.parse(group.deadlineAt);
    const label = delta > 0 ? tr('Late by ','晚交 ') + minutes(Math.ceil(delta / 60000)) :
      delta < 0 ? tr('Time to spare ','提前 ') + minutes(Math.floor(-delta / 60000)) : tr('On time · no buffer','准时交付 · 无缓冲');
    const parts = Object.entries(choice.parts).flatMap(([key,parts])=>parts.map(part=>({key,...part})))
      .sort((a,b)=>Date.parse(a.startAt)-Date.parse(b.startAt));
    const seen = new Set();
    const lines = parts.map(part=>{
      const t = taskByID(part.key);
      const previous = scheduleParts(t);
      const changed = !seen.has(t.id) && previous.length && JSON.stringify(previous) !== JSON.stringify(choice.parts[t.id]);
      seen.add(t.id);
      return `<li class="projectBlock ${part.key===choice.moved?'projectShift':''}">
        <time>${projectClock(part.startAt)} · ${minutes(part.minutes)}</time><strong>${esc(t.title)}${Date.parse(part.startAt)<preview.asOf ? tr(' · Kept',' · 保留') : t.scheduleLocked ? tr(' · Locked',' · 已固定') : ''}</strong>
        ${changed ? `<small>${tr('Previously ','原计划 ')}${previous.map(p=>projectClock(p.startAt)+' · '+minutes(p.minutes)).join(' / ')}</small>` : ''}
      </li>`;
    }).join('');
    return `<article>${title}
      <div class="projectEta">${projectClock(choice.finish)}</div>
      <strong class="${delta > 0 ? 'projectLate':'projectStatus'}">${label}</strong>
      ${choice.shortage ? `<p>${tr('Work left at deadline ','交付时还差 ')}${minutes(choice.shortage)}</p>` : ''}
      ${choice.latestStart ? `<p>${tr('Latest start ','最晚开工 ')}${projectClock(choice.latestStart)}</p>` : ''}
      ${moved ? `<p class="projectShift">${esc(moved.title)}<br>${projectClock(moved.dueAt)} → ${projectClock(choice.parts[moved.id][0].startAt)}</p>` : ''}
      ${parts.some(p=>Date.parse(p.startAt)<preview.asOf)
        ? `<p class="projectStatus">${tr('Remaining work uses recorded focus. Started blocks stay in place. Only future bookings change.',
          '按专注记录计算剩余工时。保留已开始时段，只调整后续安排。')}</p>` : ''}
      <ol class="projectRows">${lines}</ol>
      ${reviewing ? '' : `<button type="button" class="secondary" data-plan-index="${i}">${tr('Review plan ','核对方案 ')}${code} ${icon('arrow')}</button>`}
    </article>`;
  }).join('');
  const form = dialog(reviewing ? tr('Confirm project plan','确认项目排期') : tr('Compare plans','比较方案'),
    `<section class="projectPanel">
      <div class="projectMeta"><strong>${esc(group.name)}</strong><span>${tr('Due ','交付 ')}${projectClock(group.deadlineAt)}</span></div>
      <p>${esc(projectHoursSummary(preview.rules))} · ${preview.rules.split
        ? tr('Minimum block ','每段至少 ')+minutes(preview.rules.minimum) : tr('Keep each task together','每项连续完成')}</p>
      <div class="projectChoices">${cards}</div>
      <p>${reviewing ? tr('Apply every listed time to TaskDeck? Reminders tied to a start will follow it. The external calendar stays unchanged.',
        '将以上全部时段写入 TaskDeck？随计划提醒的时间将同步移动，外部日历保持不变。')
        : tr('Preview only. Times are local. A second plan appears only if delaying one eligible task within its day improves the finish.',
          '仅预览，本地时间。仅当把一项可调整任务移到当天稍后能提前交付时，才显示第二个方案。')}</p>
      ${reviewing ? '' : `<button type="button" class="small" id="reviewHours">${tr('Adjust hours','调整时段')}</button>`}
    </section>`,reviewing ? tr('Apply plan ','应用方案 ') + (selectedIndex ? 'B':'A') : null,async()=>{
      if (!reviewing) return;
      if (pendingRefresh) return projectError(draftWarning);
      if (preview.hoursSnapshot !== JSON.stringify(projectHours())) {
        return projectError(tr('Work hours changed. Preview again.','工作时间已变更，请重新试排。'));
      }
      let undo;
      if (await change(deck=>{ undo = applyDelivery(deck,preview,selectedIndex,calendarIntervals,currentFocusEnd()); })) {
        scheduleUndo = null;
        deliveryUndo = {id:group.id,value:undo};
        if (form.isConnected && modal.open) openProjects(group.id,hours,tr('Project plan applied.','已应用项目排期。'));
      }
    },`<button type="button" class="small" id="backOptions">${tr('Back','返回')}</button>`);
  if (reviewing) $('#backOptions').onclick = () => showDelivery(group,hours,preview);
  else {
    $('#reviewHours').onclick = () => openProjects(group.id,hours);
    for (const button of form.querySelectorAll('[data-plan-index]')) button.onclick = () =>
      showDelivery(group,hours,preview,Number(button.dataset.planIndex));
  }
}
