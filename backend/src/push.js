import { createHash, randomUUID } from 'node:crypto';
import { z } from 'zod';
import { activeOwner } from './mongo/users.js';
import { timeZoneSchema } from './calendar.js';
import { reminderStore } from './mongo/reminders.js';

const tokenSchema = z.string().min(30).max(4096).regex(/^[A-Za-z0-9_:.-]+$/);
const hash = token => createHash('sha256').update(token).digest('hex');
export function pushStore(database) {
  return {
    async register(userId, raw) {
      const value = z.object({ token: tokenSchema, platform: z.enum(['android', 'web']), timeZone: timeZoneSchema }).strict().parse(raw);
      await database.transaction(async (db, session) => {
        await activeOwner(db, session, userId);
        const tokenHash = hash(value.token), now = new Date();
        await db.collection('pushDevices').updateOne({ tokenHash }, { $set: { ...value, tokenHash, userId, updatedAt: now, expiresAt: new Date(+now + 30 * 86400000) } }, { upsert: true, session });
        // Bound delivery cost; keep only this account's ten most recent devices.
        const excess = await db.collection('pushDevices').find({ userId }, { session }).sort({ updatedAt: -1, tokenHash: 1 }).skip(10).project({ _id: 1 }).toArray();
        if (excess.length) await db.collection('pushDevices').deleteMany({ _id: { $in: excess.map(row => row._id) } }, { session });
      });
    },
    async unregister(userId, raw) {
      const { token } = z.object({ token: tokenSchema }).strict().parse(raw);
      await database.db.collection('pushDevices').deleteOne({ userId, tokenHash: hash(token) });
    },
  };
}

export async function dispatchPush(database, messaging, { limit = 200, now = new Date(), origin = 'https://broget-health-ai.web.app' } = {}) {
  const { db } = database, reminders = reminderStore(database);
  let processed = 0;
  for (let i = 0; i < limit; i++) {
    const lease = randomUUID();
    const row = await db.collection('notifications').findOneAndUpdate({
      $or: [{ pushStatus: { $in: ['pending', 'retry'] }, pushDueAt: { $lte: now } }, { pushStatus: 'sending', pushLeaseUntil: { $lte: now } }],
    }, { $set: { pushStatus: 'sending', pushLease: lease, pushLeaseUntil: new Date(+now + 300000) }, $inc: { pushAttempts: 1 } }, { sort: { pushDueAt: 1 }, returnDocument: 'after' });
    if (!row) break;
    const owner = { userId: row.userId, id: row.id, pushLease: lease };
    const finish = (pushStatus, extra = {}) => db.collection('notifications').updateOne(owner, { $set: { pushStatus, ...extra }, $unset: { pushLease: '', pushLeaseUntil: '' } });
    try {
      if (!row.pushExpiresAt || row.pushExpiresAt <= now || ['completed', 'dismissed'].includes(row.status) || !await reminders.eligible(row.userId, row, now)) {
        await finish('suppressed'); continue;
      }
      const devices = await db.collection('pushDevices').find({ userId: row.userId, expiresAt: { $gt: now } }).limit(10).toArray();
      if (!devices.length) { await finish('no-device'); continue; }
      let retry = false, suppressed = false, accepted = false;
      for (const device of devices) {
        const filter = { userId: row.userId, notificationId: row.id, tokenHash: device.tokenHash };
        const previous = await db.collection('pushDeliveries').findOne({ ...filter, status: { $in: ['accepted', 'invalid'] } });
        if (previous) { accepted ||= previous.status === 'accepted'; continue; }
        // Recheck the lock and consent immediately before any external send.
        if (!await reminders.eligible(row.userId, row, new Date())) { suppressed = true; break; }
        if (!await db.collection('notifications').findOne({ ...owner, status: { $nin: ['completed', 'dismissed'] } })) { suppressed = true; break; }
        if (!await db.collection('pushDevices').findOne({ userId: row.userId, tokenHash: device.tokenHash, expiresAt: { $gt: new Date() } })) continue;
        try {
          await messaging.send({ token: device.token,
            notification: { title: 'Health Broget reminder', body: 'Your private reminder is ready. Open your inbox.' },
            data: { notificationId: row.id, route: '/app/notifications' },
            android: { priority: 'high', ttl: 3600000, collapseKey: row.id, notification: { channelId: 'health_broget_reminders', tag: row.id, icon: 'ic_stat_health', color: '#17634B' } },
            webpush: { headers: { TTL: '3600', Urgency: 'normal' }, notification: { tag: row.id, icon: '/icons/Icon-192.png' }, fcmOptions: { link: `${origin}/app/notifications` } },
          });
          accepted = true;
          await db.collection('pushDeliveries').updateOne(filter, { $set: { ...filter, status: 'accepted', updatedAt: new Date(), expiresAt: new Date(+now + 90 * 86400000) } }, { upsert: true });
        } catch (error) {
          if (['messaging/registration-token-not-registered', 'messaging/invalid-registration-token'].includes(error.code)) {
            await db.collection('pushDevices').deleteOne({ userId: row.userId, tokenHash: device.tokenHash });
            await db.collection('pushDeliveries').updateOne(filter, { $set: { ...filter, status: 'invalid', expiresAt: new Date(+now + 90 * 86400000) } }, { upsert: true });
          } else retry = true;
        }
      }
      await finish(suppressed ? 'suppressed' : retry ? row.pushAttempts >= 4 ? 'failed' : 'retry' : accepted ? 'accepted' : 'no-device', { pushDueAt: new Date(+now + 300000), pushUpdatedAt: new Date() });
      processed++;
    } catch {
      await finish(row.pushAttempts >= 4 ? 'failed' : 'retry', { pushDueAt: new Date(+now + 300000) });
    }
  }
  return { processed };
}

export async function scheduledReminders(database, messaging, options = {}) {
  const { db } = database, now = new Date();
  const system = await db.collection('systemState').findOne({ id: 'reminder-settings' });
  if (system?.paused) return;
  const state = await db.collection('systemState').findOne({ id: 'reminder-cursor' });
  const query = { id: 'preferences', notifications: true, ...(state?.lastUserId ? { userId: { $gt: state.lastUserId } } : {}) };
  const rows = await db.collection('preferences').find(query).sort({ userId: 1 }).limit(500).toArray();
  const reminders = reminderStore(database);
  for (const row of rows) {
    try { await reminders.generate(row.userId, now); } catch (error) {
      if (error.code !== 'account-unavailable') console.error(JSON.stringify({ event: 'reminder_generation_failed', code: 'generation-failed' }));
    }
  }
  await db.collection('systemState').updateOne({ id: 'reminder-cursor' }, { $set: { lastUserId: rows.length === 500 ? rows.at(-1).userId : null, updatedAt: now } }, { upsert: true });
  await dispatchPush(database, messaging, options);
}
