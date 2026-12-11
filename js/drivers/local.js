// Local driver — the whole API against localStorage, single browser only.
// Exists so the app is demo-able (and testable) without a Supabase project,
// and so an unconfigured deploy degrades to something usable rather than a
// stack trace. Mirrors the SQL functions in supabase-schema.sql exactly.

const KEY = 'shmaybe.local.v1';
const ALPHABET = 'abcdefghjkmnpqrstuvwxyz23456789';

const uuid = () => (crypto.randomUUID ? crypto.randomUUID()
  : 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, c => {
      const r = Math.random() * 16 | 0;
      return (c === 'x' ? r : (r & 0x3 | 0x8)).toString(16);
    }));

const slugify = () => Array.from({ length: 12 },
  () => ALPHABET[Math.floor(Math.random() * ALPHABET.length)]).join('');

function db() {
  try { return JSON.parse(localStorage.getItem(KEY)) || { plans: {} }; }
  catch { return { plans: {} }; }
}
function write(d) { localStorage.setItem(KEY, JSON.stringify(d)); }

function plan(d, slug) {
  const p = d.plans[slug];
  if (!p) throw new Error('No such plan');
  return p;
}
function auth(d, slug, token) {
  const p = plan(d, slug);
  const me = p.participants.find(x => x.claimToken === token);
  if (!me) throw new Error('Not your row to edit');
  return me;
}
const stamp = () => new Date().toISOString();

export const mode = 'local';

export async function createPlan({ title, start, end, activity, name, mode = 'open',
                                   date = null, startTime = null, endTime = null,
                                   location = '', notes = '', capacity = null }) {
  const label = String(activity || '').trim() || String(title || '').trim();
  if (!label) throw new Error('Say what you want to do');
  const fixed = mode === 'fixed';
  if (fixed && !date) throw new Error('A date is needed when you already know when');
  // A fixed activity's window only exists so the solver has something to work
  // with if it ever opens up.
  let from = fixed ? (start && start < date ? start : date) : start;
  let to   = fixed ? (end && end > date ? end : date) : end;
  if (!from || !to) throw new Error('When could this happen?');
  if (to < from) throw new Error('The window ends before it starts');
  const d = db();
  const slug = slugify();
  const token = uuid();
  const me = name?.trim()
    ? { id: uuid(), name: name.trim(), claimToken: token, weekdays: [], blackouts: [],
        blackoutRanges: [], onlyDates: [], noticeDays: 0, note: '', unlocks: [],
        interests: {}, updatedAt: stamp() }
    : null;
  d.plans[slug] = {
    id: uuid(), slug, title: label, createdBy: me ? me.id : null, window: { start: from, end: to },
    activities: [{
      id: uuid(), title: label, detail: '', proposedBy: name?.trim() || '', createdAt: stamp(),
      mode: fixed ? 'fixed' : 'open', date: date || null,
      startTime: startTime || null, endTime: endTime || null,
      location: location || '', locationUrl: '', notes: notes || '',
      capacity: capacity || null, proposals: [],
    }],
    participants: me ? [me] : [],
    updatedAt: stamp(),
  };
  const firstActivity = d.plans[slug].activities[0];
  if (me) me.interests[firstActivity.id] = { level: 'yes', note: '' };
  write(d);
  // activityId matters now that the activity is the thing being created, and
  // the SQL side returns it — keep the two in step.
  return { slug, participantId: me?.id ?? null, token, activityId: firstActivity.id };
}

export async function getPlan(slug) {
  const p = db().plans[slug];
  if (!p) return null;
  // Never hand the claim tokens back to the client.
  return {
    ...p,
    // The plan is named by its oldest surviving idea; plan.title is only a
    // fallback for data that predates the one-level model.
    title: p.activities[0]?.title || p.title,
    ownerId: p.createdBy || p.participants[0]?.id || null,
    activities: p.activities.map(a => ({ ...a, finalRsvps: undefined })),
    participants: p.participants.map(({ claimToken, ...rest }) => ({ ...rest, claimed: !!claimToken })),
  };
}

export async function getPlanCards(slugs) {
  const d = db();
  const today = new Date().toISOString().slice(0, 10);
  const out = [];
  for (const slug of (slugs || []).slice(0, 60)) {
    const p = d.plans[slug];
    if (!p || !p.activities.length) continue;
    // Whatever is happening next: a future date first, then something still
    // undated (being worked out is not the same as being over), then the most
    // recent thing that already happened.
    const rank = a => (a.date == null ? 1 : a.date >= today ? 0 : 2);
    const a = [...p.activities].sort((x, y) =>
      rank(x) - rank(y)
      || (rank(x) === 0 ? (x.date < y.date ? -1 : 1)
         : rank(x) === 2 ? (x.date > y.date ? -1 : 1)
         : (x.createdAt < y.createdAt ? -1 : 1)))[0];
    out.push({
      slug, activityId: a.id, title: a.title, detail: a.detail || '',
      date: a.date || null, startTime: a.startTime || null, location: a.location || '',
      mode: a.mode || 'open', finalCode: a.finalizedAt ? a.finalCode : null,
      activityCount: p.activities.length,
      peopleCount: p.participants.length,
      comingCount: p.participants.filter(x => x.interests?.[a.id]?.level === 'yes').length,
    });
  }
  return out;
}

export async function whoami(slug, token) {
  const p = db().plans[slug];
  if (!p) return null;
  const me = p.participants.find(x => x.claimToken === token);
  return me ? { participantId: me.id, name: me.name } : null;
}

export async function releaseParticipant(slug, token) {
  const d = db();
  const me = auth(d, slug, token);
  const name = me.name;
  me.claimToken = null;
  me.updatedAt = stamp();
  write(d);
  return { ok: true, name };
}

export async function joinPlan(slug, name) {
  const d = db();
  const p = plan(d, slug);
  if (!String(name || '').trim()) throw new Error('A name is required');
  const clean = name.trim();
  const token = uuid();
  const existing = p.participants.find(x => x.name.toLowerCase() === clean.toLowerCase());
  if (existing) {
    if (existing.claimToken) { const e = new Error(`Someone already claimed the name ${existing.name}`); e.taken = true; throw e; }
    existing.claimToken = token;
    existing.updatedAt = stamp();
    write(d);
    return { participantId: existing.id, token };
  }
  const me = { id: uuid(), name: clean, claimToken: token, weekdays: [], blackouts: [],
    blackoutRanges: [], onlyDates: [], noticeDays: 0, note: '', unlocks: [],
    interests: {}, updatedAt: stamp() };
  p.participants.push(me);
  write(d);
  return { participantId: me.id, token };
}

export async function updateParticipant(slug, token, patch) {
  const d = db();
  const me = auth(d, slug, token);
  for (const [k, v] of Object.entries(patch)) {
    if (k === 'name') {
      const clean = String(v).trim();
      if (!clean) continue;
      if (plan(d, slug).participants.some(x => x.id !== me.id && x.name.toLowerCase() === clean.toLowerCase())) {
        throw new Error(`Somebody in this plan is already called ${clean}`);
      }
      me.name = clean;
    } else me[k] = v;
  }
  me.updatedAt = stamp();
  write(d);
  return { ok: true };
}

export async function fillInFor(slug, token, name, patch = {}, interests = {}) {
  const d = db();
  auth(d, slug, token);                       // caller must be in the plan
  const p = plan(d, slug);
  const clean = String(name || '').trim();
  if (!clean) throw new Error('A name is required');

  let who = p.participants.find(x => x.name.toLowerCase() === clean.toLowerCase());
  if (!who) {
    who = { id: uuid(), name: clean, claimToken: null, weekdays: [], blackouts: [],
            blackoutRanges: [], onlyDates: [], noticeDays: 0, note: '', unlocks: [],
            interests: {}, updatedAt: stamp() };
    p.participants.push(who);
  } else if (who.claimToken) {
    throw new Error(`${who.name} has joined and controls their own answers`);
  }

  for (const [k, v] of Object.entries(patch)) {
    if (k === 'name') { if (String(v).trim()) who.name = String(v).trim(); }
    else who[k] = v;
  }
  for (const [actId, level] of Object.entries(interests || {})) {
    if (!['yes', 'maybe', 'no', 'pending'].includes(level)) continue;
    if (!p.activities.some(a => a.id === actId)) continue;
    who.interests[actId] = { level, note: who.interests[actId]?.note || '' };
  }
  who.updatedAt = stamp();
  write(d);
  return { participantId: who.id };
}

export async function inviteParticipant(slug, token, name) {
  const d = db();
  const me = auth(d, slug, token);
  const p = plan(d, slug);
  const clean = String(name || '').trim();
  if (!clean) throw new Error('Who are you inviting?');

  const existing = p.participants.find(x => x.name.toLowerCase() === clean.toLowerCase());
  if (existing) {
    return { participantId: existing.id, name: clean, created: false, joined: !!existing.claimToken };
  }
  const row = { id: uuid(), name: clean, claimToken: null, invitedBy: me.id,
    weekdays: [], blackouts: [], blackoutRanges: [], onlyDates: [], noticeDays: 0,
    note: '', unlocks: [], interests: {}, updatedAt: stamp() };
  p.participants.push(row);
  write(d);
  return { participantId: row.id, name: clean, created: true };
}

export async function removeParticipant(slug, token, participantId) {
  const d = db();
  const me = auth(d, slug, token);
  const p = plan(d, slug);
  const target = p.participants.find(x => x.id === participantId);
  if (!target) throw new Error('Nobody by that id in this plan');
  if (target.claimToken) throw new Error(`${target.name} has joined, so only they can step out`);

  const owner = p.createdBy || p.participants[0]?.id;
  if (me.id !== owner && target.invitedBy !== me.id) {
    throw new Error(`Only whoever started the plan, or whoever invited ${target.name}, can withdraw that`);
  }
  p.participants = p.participants.filter(x => x.id !== participantId);
  write(d);
  return { ok: true, name: target.name };
}

export async function setInterest(slug, token, activityId, level, note) {
  if (!['yes', 'maybe', 'no', 'pending'].includes(level)) throw new Error(`Unknown interest level ${level}`);
  const d = db();
  const me = auth(d, slug, token);
  if (!plan(d, slug).activities.some(a => a.id === activityId)) {
    throw new Error('That activity is not part of this plan');
  }
  const prev = me.interests[activityId] || { level: 'pending', note: '' };
  me.interests[activityId] = { level, note: note ?? prev.note };
  me.updatedAt = stamp();
  write(d);
  return { ok: true };
}

export async function addActivity(slug, token, title, detail = '', mode = 'open', date = null, startTime = null) {
  const d = db();
  const me = auth(d, slug, token);
  const p = plan(d, slug);
  if (!String(title || '').trim()) throw new Error('The activity needs a name');
  if (p.activities.length >= 12) throw new Error('That is already a dozen options — retire one first');
  if (mode === 'fixed' && !date) throw new Error('A fixed activity needs its date');
  const a = { id: uuid(), title: title.trim(), detail: String(detail || '').trim(),
              proposedBy: me.name, createdAt: stamp(),
              mode: mode === 'fixed' ? 'fixed' : 'open', date: date || null,
              startTime: startTime || null, endTime: null, location: '', locationUrl: '',
              notes: '', capacity: null, proposals: [] };
  p.activities.push(a);
  me.interests[a.id] = { level: 'yes', note: '' };   // proposing counts as being up for it
  p.updatedAt = stamp();
  write(d);
  return { activityId: a.id };
}

export async function updateActivity(slug, token, activityId, title, detail) {
  const d = db();
  const me = auth(d, slug, token);
  const a = plan(d, slug).activities.find(x => x.id === activityId);
  // An idea nobody claims belongs to the plan, so anyone in it can tend it.
  if (!a || !(a.proposedBy === me.name || !a.proposedBy)) {
    throw new Error('Only the person who proposed it can edit it');
  }
  if (String(title || '').trim()) a.title = title.trim();
  if (detail != null) a.detail = detail;
  plan(d, slug).updatedAt = stamp();
  write(d);
  return { ok: true };
}

export async function updateWindow(slug, token, start, end) {
  const d = db();
  auth(d, slug, token);
  if (end < start) throw new Error('The window ends before it starts');
  const p = plan(d, slug);
  p.window = { start, end };
  p.updatedAt = stamp();
  write(d);
  return { ok: true };
}

export async function updateActivityDetails(slug, token, activityId, patch) {
  const d = db();
  const me = auth(d, slug, token);
  const p = plan(d, slug);
  const a = p.activities.find(x => x.id === activityId);
  if (!a || !(a.proposedBy === me.name || !a.proposedBy)) {
    throw new Error('Only the person who put this up can edit it');
  }
  const map = { title: 'title', detail: 'detail', notes: 'notes', location: 'location',
                locationUrl: 'locationUrl', capacity: 'capacity', date: 'date',
                startTime: 'startTime', endTime: 'endTime' };
  for (const [k, field] of Object.entries(map)) {
    if (!(k in patch)) continue;
    if (k === 'title') { if (String(patch[k]).trim()) a.title = String(patch[k]).trim(); }
    else if (k === 'capacity') a.capacity = Number(patch[k]) || null;
    else a[field] = patch[k] || (k === 'date' || k.endsWith('Time') ? null : '');
  }
  // A date outside the window would vanish from every candidate list.
  if (patch.date) {
    if (patch.date < p.window.start) p.window.start = patch.date;
    if (patch.date > p.window.end) p.window.end = patch.date;
  }
  p.updatedAt = stamp();
  write(d);
  return { ok: true };
}

const CODE_ALPHABET = 'abcdefghjkmnpqrstuvwxyz23456789';
const shortCode = () => Array.from({ length: 7 },
  () => CODE_ALPHABET[Math.floor(Math.random() * CODE_ALPHABET.length)]).join('');

function ownedActivity(d, slug, token, activityId) {
  const me = auth(d, slug, token);
  const a = plan(d, slug).activities.find(x => x.id === activityId);
  if (!a || !(a.proposedBy === me.name || !a.proposedBy)) {
    throw new Error('Only the person who put this up can post the final details');
  }
  return a;
}

export async function finalizeActivity(slug, token, activityId, patch = {}) {
  const d = db();
  const a = ownedActivity(d, slug, token, activityId);
  const p = plan(d, slug);
  if (patch.date) a.date = patch.date;
  if (patch.startTime) a.startTime = patch.startTime;
  if (patch.endTime) a.endTime = patch.endTime;
  if (patch.location != null) a.location = patch.location;
  if (patch.capacity != null) a.capacity = Number(patch.capacity) || null;
  if (patch.note != null) a.finalNote = patch.note;

  if (!a.date) throw new Error('A final call needs a date — that is the one detail people act on');

  a.finalCode = a.finalCode || shortCode();
  a.finalizedAt = a.finalizedAt || stamp();
  if (a.date < p.window.start) p.window.start = a.date;
  if (a.date > p.window.end) p.window.end = a.date;
  p.updatedAt = stamp();
  write(d);
  return { code: a.finalCode, date: a.date };
}

export async function unfinalizeActivity(slug, token, activityId) {
  const d = db();
  const a = ownedActivity(d, slug, token, activityId);
  a.finalizedAt = null;          // the code is kept, so reposting revives the link
  plan(d, slug).updatedAt = stamp();
  write(d);
  return { ok: true };
}

/** Find a live final call by its code alone — no slug, no token. */
function byCode(d, code) {
  for (const p of Object.values(d.plans || {})) {
    const a = (p.activities || []).find(x => x.finalCode === code && x.finalizedAt);
    if (a) return { plan: p, activity: a };
  }
  return null;
}

export async function getFinal(code) {
  const d = db();
  const hit = byCode(d, code);
  if (!hit) return null;
  const { plan: p, activity: a } = hit;
  return {
    code: a.finalCode, title: a.title, detail: a.detail, notes: a.notes,
    finalNote: a.finalNote || '', date: a.date, startTime: a.startTime, endTime: a.endTime,
    location: a.location, locationUrl: a.locationUrl, capacity: a.capacity,
    host: a.proposedBy, finalizedAt: a.finalizedAt,
    fromPlan: p.participants.filter(x => x.interests?.[a.id]?.level === 'yes')
      .map(x => x.name).sort(),
    walkUps: (a.finalRsvps || []).filter(r => r.response !== 'cant')
      .map(r => ({ name: r.name, response: r.response, note: r.note })),
  };
}

export async function finalRsvp(code, name, response = 'trying', note = '') {
  if (!String(name || '').trim()) throw new Error('What should we call you?');
  if (!['coming', 'trying', 'cant'].includes(response)) throw new Error(`Unknown response ${response}`);
  const d = db();
  const hit = byCode(d, code);
  if (!hit) throw new Error('That link is not live');
  hit.activity.finalRsvps = hit.activity.finalRsvps || [];
  const row = { id: uuid(), name: String(name).trim(), response, note: String(note || '').trim(),
                editToken: uuid(), createdAt: stamp() };
  hit.activity.finalRsvps.push(row);
  hit.plan.updatedAt = stamp();
  write(d);
  return { id: row.id, token: row.editToken };
}

export async function updateFinalRsvp(code, token, response, note) {
  if (!['coming', 'trying', 'cant'].includes(response)) throw new Error(`Unknown response ${response}`);
  const d = db();
  const hit = byCode(d, code);
  if (!hit) throw new Error('That link is not live');
  const row = (hit.activity.finalRsvps || []).find(r => r.editToken === token);
  if (!row) throw new Error('That reply is not yours');
  row.response = response;
  if (note != null) row.note = note;
  hit.plan.updatedAt = stamp();
  write(d);
  return { ok: true };
}

export async function proposeDate(slug, token, activityId, date, startTime, note) {
  const d = db();
  const me = auth(d, slug, token);
  const a = plan(d, slug).activities.find(x => x.id === activityId);
  if (!a) throw new Error('That activity is not part of this plan');
  if (!date) throw new Error('Which date?');
  a.proposals = a.proposals || [];
  const existing = a.proposals.find(x => x.participantId === me.id && x.date === date);
  if (existing) { existing.startTime = startTime || null; existing.note = note || ''; }
  else a.proposals.push({ id: uuid(), participantId: me.id, date,
                          startTime: startTime || null, note: note || '' });
  plan(d, slug).updatedAt = stamp();
  write(d);
  return { ok: true };
}

export async function withdrawDateProposal(slug, token, proposalId) {
  const d = db();
  const me = auth(d, slug, token);
  const p = plan(d, slug);
  let hit = false;
  for (const a of p.activities) {
    const before = (a.proposals || []).length;
    a.proposals = (a.proposals || []).filter(x => !(x.id === proposalId && x.participantId === me.id));
    if (a.proposals.length !== before) hit = true;
  }
  if (!hit) throw new Error('That suggestion is not yours');
  p.updatedAt = stamp();
  write(d);
  return { ok: true };
}

export async function archiveActivity(slug, token, activityId) {
  const d = db();
  const me = auth(d, slug, token);
  const p = plan(d, slug);
  if (p.activities.length <= 1) {
    throw new Error('That is the only idea here — put up another before retiring it');
  }
  const a = p.activities.find(x => x.id === activityId);
  if (!a || !(a.proposedBy === me.name || !a.proposedBy)) {
    throw new Error('Only the person who proposed it can retire it');
  }
  p.activities = p.activities.filter(x => x.id !== activityId);
  p.participants.forEach(x => delete x.interests[activityId]);
  p.updatedAt = stamp();
  write(d);
  return { ok: true };
}

export async function updatePlan(slug, token, title, start, end) {
  const d = db();
  auth(d, slug, token);
  if (end < start) throw new Error('The window ends before it starts');
  const p = plan(d, slug);
  if (String(title || '').trim()) p.title = title.trim();
  p.window = { start, end };
  p.updatedAt = stamp();
  write(d);
  return { ok: true };
}

export async function pulse(slug) {
  const p = db().plans[slug];
  if (!p) return null;
  return [p.updatedAt, ...p.participants.map(x => x.updatedAt)].sort().pop();
}
