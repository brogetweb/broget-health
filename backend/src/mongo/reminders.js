import { reminderCandidates, reminderPreferencesSchema, defaultReminders } from '../reminder_policy.js';
import { localDateKey, localHour } from '../calendar.js';
import { activeOwner } from './users.js';
import { StoreError } from './errors.js';
export function reminderStore(database) {
  const { db } = database;
  async function context(userId, now, session) {
    const options = session ? { session } : {};
    const user = await db.collection('users').findOne({ userId, deleting: false, disabled: { $ne: true } }, options);
    if (!user) throw new StoreError(403, 'account-unavailable');
    const [state, settings, saved, device] = [
      await db.collection('reportState').findOne({ userId }, options),
      await db.collection('preferences').findOne({ userId, id: 'preferences' }, options),
      await db.collection('preferences').findOne({ userId, id: 'reminders' }, options),
      await db.collection('pushDevices').findOne({ userId }, options),
    ];
    const zone = state?.timeZone ?? device?.timeZone ?? 'UTC', today = localDateKey(now, zone);
    const preferences = reminderPreferencesSchema.parse(saved?.value ?? defaultReminders);
    const [summary, water] = [
      await db.collection('dailySummaries').findOne({ userId, date: today }, options),
      await db.collection('waterEntries').find({ userId, date: today }, options).limit(100).toArray(),
    ];
    const loggedMeals = await db.collection('meals').find({ userId, localDate: today }, { ...options, projection: { mealType: 1 } }).limit(1000).toArray();
    const mealTypes = Object.fromEntries(['breakfast', 'lunch', 'dinner', 'snack'].map(type => [type, loggedMeals.filter(meal => meal.mealType === type).length]));
    const minute = Number(new Intl.DateTimeFormat('en-US', { timeZone: zone, minute: '2-digit' }).format(now));
    const weekday = new Date(`${today}T12:00:00Z`).getUTCDay();
    const lastWaterAt = water.reduce((latest, entry) => !latest || entry.recordedAt > latest ? entry.recordedAt : latest, null);
    return { zone, today, preferences, candidates: reminderCandidates({ enabled: settings?.notifications === true,
      preferences, today, hour: localHour(now, zone), minute, summary: { ...summary, mealTypes }, health: user.health,
      waterMl: water.reduce((sum, entry) => sum + entry.ml, 0), lastWaterAt, now, weekday }) };
  }
  return {
    async preferences(userId) {
      const row = await db.collection('preferences').findOne({ userId, id: 'reminders' });
      return reminderPreferencesSchema.parse(row?.value ?? defaultReminders);
    },
    async savePreferences(userId, raw) {
      const value = reminderPreferencesSchema.parse(raw);
      await database.transaction(async (db, session) => {
        await activeOwner(db, session, userId);
        await db.collection('preferences').updateOne({ userId, id: 'reminders' }, { $set: { value } }, { session, upsert: true });
      });
    },
    async eligible(userId, notification, now = new Date()) {
      const ctx = await context(userId, now);
      if (notification.kind === 'admin') {
        const settings = await db.collection('preferences').findOne({ userId, id: 'preferences' });
        const h = localHour(now, ctx.zone), p = ctx.preferences;
        const quiet = p.quietStart === p.quietEnd ? false : p.quietStart < p.quietEnd ? h >= p.quietStart && h < p.quietEnd : h >= p.quietStart || h < p.quietEnd;
        return settings?.notifications === true && !quiet;
      }
      return ctx.candidates.some(candidate => candidate.id === notification.id);
    },
    async generate(userId, now = new Date()) {
      return database.transaction(async (db, session) => {
        await activeOwner(db, session, userId);
        const { zone, today, preferences, candidates } = await context(userId, now, session);
        const count = await db.collection('notifications').countDocuments({ userId, date: today }, { session });
        let created = 0;
        for (const candidate of candidates) {
          if (created + count >= preferences.dailyLimit) break;
          const filter = { userId, id: candidate.id };
          if (await db.collection('notifications').findOne(filter, { session })) continue;
          await db.collection('notifications').insertOne({ ...candidate, userId, date: today, timeZone: zone,
            status: 'unread', pushStatus: 'pending', pushDueAt: now, pushExpiresAt: new Date(+now + 2 * 3600000), pushAttempts: 0, createdAt: now }, { session });
          await db.collection('engagementEvents').insertOne({ userId, id: `reminder_${candidate.id}`, type: 'reminder_created', subjectId: candidate.id, date: today, createdAt: now }, { session });
          created++;
        }
        return { created, pushDelivery: 'scheduled' };
      });
    },
    async page(userId, cursor) {
      const filter = { userId };
      if (cursor) {
        const previous = await db.collection('notifications').findOne({ userId, id: cursor });
        if (!previous) throw new StoreError(400, 'invalid-input');
        filter.$or = [{ createdAt: { $lt: previous.createdAt } }, { createdAt: previous.createdAt, id: { $lt: cursor } }];
      }
      const rows = await db.collection('notifications').find(filter, { projection: { _id: 0, pushLease: 0, pushLeaseUntil: 0 } }).sort({ createdAt: -1, id: -1 }).limit(21).toArray();
      return { notifications: rows.slice(0, 20), nextCursor: rows.length > 20 ? rows[19].id : null };
    },
    async action(userId, id, action) {
      await database.transaction(async (db, session) => {
        await activeOwner(db, session, userId);
        const changed = await db.collection('notifications').updateOne({ userId, id }, { $set: { status: action, updatedAt: new Date() } }, { session });
        if (!changed.matchedCount) throw new StoreError(404, 'not-found');
        await db.collection('engagementEvents').updateOne({ userId, id: `${id}_${action}` }, { $setOnInsert: { userId, id: `${id}_${action}`, type: `reminder_${action}`, subjectId: id, createdAt: new Date() } }, { upsert: true, session });
      });
    },
  };
}
