import express from 'express';
import { randomUUID } from 'node:crypto';
import { z } from 'zod';
import { StoreError } from './mongo/errors.js';
import { userStore, nameSchema, activeOwner } from './mongo/users.js';
import { localDateKey } from './calendar.js';

const targetId = z.string().min(1).max(128).refine(value => !/[\x00-\x1f]/.test(value));
const safeUser = user => ({ uid: user.uid, email: user.email ?? '', name: user.displayName ?? '', disabled: user.disabled,
  emailVerified: user.emailVerified, createdAt: user.metadata.creationTime, lastSignInAt: user.metadata.lastSignInTime });
export function adminRouter(database, identity) {
  const router = express.Router(), { db } = database, users = userStore(database);
  router.use(async (req, res, next) => {
    try {
      const admin = await db.collection('adminAccounts').findOne({ userId: req.uid, enabled: true });
      if (!req.superAdmin || !req.emailVerified || !admin) throw new StoreError(403, 'super-admin-required');
      if (req.method !== 'GET' && (!Number.isFinite(req.authTime) || Date.now() / 1000 - req.authTime > 300)) throw new StoreError(401, 'recent-login-required');
      next();
    } catch (error) { next(error); }
  });
  async function audit(req, action, target, effect) {
    const id = randomUUID();
    await db.collection('adminAudit').insertOne({ id, actorId: req.uid, targetId: target, action, status: 'requested', createdAt: new Date() });
    try {
      const result = await effect();
      await db.collection('adminAudit').updateOne({ id }, { $set: { status: 'completed', completedAt: new Date() } });
      return result;
    } catch (error) {
      await db.collection('adminAudit').updateOne({ id }, { $set: { status: 'failed', completedAt: new Date() } });
      throw error;
    }
  }
  async function mutable(req, uid) {
    targetId.parse(uid);
    if (uid === req.uid || await db.collection('adminAccounts').findOne({ userId: uid, enabled: true })) throw new StoreError(409, 'protected-admin-account');
  }
  router.get('/session', (req, res) => res.json({ superAdmin: true, userId: req.uid }));
  router.get('/overview', async (req, res) => {
    const [users, disabled, deleting, meals, water, pending, failed, devices, settings] = await Promise.all([
      db.collection('users').countDocuments({ deleting: false }), db.collection('users').countDocuments({ disabled: true, deleting: false }),
      db.collection('users').countDocuments({ deleting: true, deletedAt: { $exists: false } }), db.collection('meals').countDocuments(),
      db.collection('waterEntries').countDocuments(), db.collection('notifications').countDocuments({ pushStatus: { $in: ['pending', 'retry', 'sending'] } }),
      db.collection('notifications').countDocuments({ pushStatus: 'failed' }), db.collection('pushDevices').countDocuments({ expiresAt: { $gt: new Date() } }),
      db.collection('systemState').findOne({ id: 'reminder-settings' }, { projection: { _id: 0 } }),
    ]);
    res.json({ users, disabled, deleting, meals, waterEntries: water, pendingPush: pending, failedPush: failed, registeredDevices: devices, remindersPaused: settings?.paused ?? false });
  });
  router.get('/users', async (req, res) => {
    const { query, cursor } = z.object({ query: z.string().trim().max(160).optional(), cursor: z.string().max(2048).optional() }).strict().parse(req.query);
    let records, nextCursor = null;
    if (query) {
      let found;
      try { found = query.includes('@') ? await identity.auth.getUserByEmail(query) : await identity.auth.getUser(query); }
      catch (error) { if (error.code !== 'auth/user-not-found' && error.code !== 'auth/invalid-uid') throw error; }
      records = found ? [found] : [];
    } else {
      const page = await identity.auth.listUsers(50, cursor); records = page.users; nextCursor = page.pageToken ?? null;
    }
    const ids = records.map(user => user.uid);
    const profiles = await db.collection('users').find({ userId: { $in: ids } }, { projection: { userId: 1, name: 1, deleting: 1 } }).toArray();
    const admins = await db.collection('adminAccounts').find({ userId: { $in: ids }, enabled: true }).project({ userId: 1 }).toArray();
    res.json({ users: records.map(user => ({ ...safeUser(user), profileName: profiles.find(p => p.userId === user.uid)?.name ?? '',
      deleting: profiles.some(p => p.userId === user.uid && p.deleting), superAdmin: admins.some(p => p.userId === user.uid) })), nextCursor });
  });
  router.get('/users/:uid', async (req, res) => {
    const uid = targetId.parse(req.params.uid);
    res.json(await audit(req, 'account.view', uid, async () => {
      const [user, profile, meals, water, notifications, events, preferences, role] = await Promise.all([
        identity.auth.getUser(uid), db.collection('users').findOne({ userId: uid }, { projection: { _id: 0, revision: 0 } }),
        db.collection('meals').find({ userId: uid }, { projection: { _id: 0 } }).sort({ eatenAt: -1 }).limit(20).toArray(),
        db.collection('waterEntries').find({ userId: uid }, { projection: { _id: 0 } }).sort({ recordedAt: -1 }).limit(20).toArray(),
        db.collection('notifications').find({ userId: uid }, { projection: { _id: 0, pushLease: 0, pushLeaseUntil: 0 } }).sort({ createdAt: -1 }).limit(20).toArray(),
        db.collection('engagementEvents').find({ userId: uid }, { projection: { _id: 0 } }).sort({ createdAt: -1 }).limit(20).toArray(),
        db.collection('preferences').find({ userId: uid }, { projection: { _id: 0 } }).toArray(),
        db.collection('adminAccounts').findOne({ userId: uid, enabled: true }),
      ]);
      return { user: { ...safeUser(user), superAdmin: !!role }, profile, meals, water, notifications, events, preferences };
    }));
  });
  router.post('/users', async (req, res) => {
    const input = z.object({ name: nameSchema, email: z.email().max(254) }).strict().parse(req.body);
    const user = await audit(req, 'account.create', input.email, async () => {
      const created = await identity.auth.createUser({ email: input.email, displayName: input.name, emailVerified: false });
      try { await users.ensure(created.uid, input.name); }
      catch (error) { await identity.auth.deleteUser(created.uid); throw error; }
      return safeUser(created);
    });
    res.status(201).json({ user });
  });
  router.put('/users/:uid/profile', async (req, res) => {
    const uid = targetId.parse(req.params.uid);
    const { name } = z.object({ name: nameSchema }).strict().parse(req.body);
    const profile = await audit(req, 'profile.update', uid, async () => {
      await database.transaction(async (db, session) => {
        await activeOwner(db, session, uid);
        await db.collection('users').updateOne({ userId: uid }, { $set: { name, updatedAt: new Date() } }, { session });
      });
      await identity.auth.updateUser(uid, { displayName: name });
      return users.get(uid);
    });
    res.json({ profile });
  });
  router.post('/users/:uid/action', async (req, res) => {
    const uid = targetId.parse(req.params.uid);
    const { action } = z.object({ action: z.enum(['disable', 'enable', 'revoke-sessions', 'request-password-reset']) }).strict().parse(req.body);
    if (action !== 'request-password-reset') await mutable(req, uid);
    const result = await audit(req, `account.${action}`, uid, async () => {
      if (action === 'request-password-reset') return { email: (await identity.auth.getUser(uid)).email };
      if (action === 'revoke-sessions') await identity.auth.revokeRefreshTokens(uid);
      else {
        const disabled = action === 'disable';
        if (await db.collection('users').findOne({ userId: uid, deleting: true })) throw new StoreError(409, 'account-deleting');
        // Deny local API access before disabling identity; keep denial on errors.
        if (disabled) {
          await users.ensure(uid);
          await database.transaction(async (db, session) => {
            await db.collection('systemState').updateOne({ id: 'admin-role-lock' }, { $inc: { revision: 1 } }, { session, upsert: true });
            if (await db.collection('adminAccounts').findOne({ userId: uid, enabled: true }, { session })) throw new StoreError(409, 'protected-admin-account');
            const changed = await db.collection('users').updateOne({ userId: uid, deleting: false }, { $set: { disabled: true }, $inc: { revision: 1 } }, { session });
            if (!changed.matchedCount) throw new StoreError(409, 'account-deleting');
          });
        }
        await identity.auth.updateUser(uid, { disabled });
        if (!disabled) await db.collection('users').updateOne({ userId: uid, deleting: false }, { $set: { disabled: false } });
        if (disabled) { await identity.auth.revokeRefreshTokens(uid); await db.collection('pushDevices').deleteMany({ userId: uid }); }
      }
      return { ok: true };
    });
    res.json(result);
  });
  router.delete('/users/:uid', async (req, res) => {
    const uid = targetId.parse(req.params.uid);
    z.object({ confirmation: z.literal(uid) }).strict().parse(req.body);
    await mutable(req, uid);
    await audit(req, 'account.delete', uid, async () => { await users.ensure(uid); await users.beginDeletion(uid); });
    res.status(202).json({ deletionQueued: true });
  });
  router.put('/users/:uid/role', async (req, res) => {
    const uid = targetId.parse(req.params.uid);
    const { superAdmin, confirmation } = z.object({ superAdmin: z.boolean(), confirmation: z.literal(uid) }).strict().parse(req.body);
    if (uid === req.uid) throw new StoreError(409, 'protected-admin-account');
    const target = await identity.auth.getUser(uid);
    if (superAdmin && (target.disabled || !target.emailVerified)) throw new StoreError(400, 'verified-account-required');
    if (await db.collection('users').findOne({ userId: uid, deleting: true })) throw new StoreError(409, 'account-deleting');
    await audit(req, superAdmin ? 'role.grant' : 'role.revoke', uid, async () => {
      if (superAdmin) await users.ensure(uid);
      await database.transaction(async (db, session) => {
        await db.collection('systemState').updateOne({ id: 'admin-role-lock' }, { $inc: { revision: 1 } }, { upsert: true, session });
        if (!await db.collection('adminAccounts').findOne({ userId: req.uid, enabled: true }, { session })) throw new StoreError(403, 'super-admin-required');
        if (superAdmin) await activeOwner(db, session, uid);
        await db.collection('adminAccounts').updateOne({ userId: uid }, { $set: { enabled: superAdmin, updatedBy: req.uid, updatedAt: new Date() } }, { upsert: true, session });
      });
      await identity.auth.setCustomUserClaims(uid, { ...target.customClaims, superAdmin });
      if (!superAdmin) await identity.auth.revokeRefreshTokens(uid);
    });
    res.json({ ok: true });
  });
  router.get('/audit', async (req, res) => {
    const { before } = z.object({ before: z.string().max(1000).optional() }).strict().parse(req.query);
    let filter = {};
    if (before) {
      let cursor;
      try { cursor = z.object({ time: z.iso.datetime(), id: z.string().uuid() }).strict().parse(JSON.parse(Buffer.from(before, 'base64url').toString())); }
      catch { throw new StoreError(400, 'invalid-input'); }
      const date = new Date(cursor.time);
      filter = { $or: [{ createdAt: { $lt: date } }, { createdAt: date, id: { $lt: cursor.id } }] };
    }
    const entries = await db.collection('adminAudit').find(filter, { projection: { _id: 0 } }).sort({ createdAt: -1, id: -1 }).limit(100).toArray();
    res.json({ entries, nextCursor: entries.length === 100 ? Buffer.from(JSON.stringify({ time: entries.at(-1).createdAt.toISOString(), id: entries.at(-1).id })).toString('base64url') : null });
  });
  router.get('/notifications', async (req, res) => res.json({ entries: await db.collection('notifications').find({}, { projection: { _id: 0, pushLease: 0, pushLeaseUntil: 0 } }).sort({ createdAt: -1 }).limit(100).toArray() }));
  router.post('/notifications', async (req, res) => {
    const input = z.object({ userId: targetId, title: z.string().trim().min(1).max(100), body: z.string().trim().min(1).max(600) }).strict().parse(req.body);
    await audit(req, 'notification.create', input.userId, async () => {
      await database.transaction(async (db, session) => {
        const user = await db.collection('users').findOne({ userId: input.userId, deleting: false, disabled: { $ne: true } }, { session });
        if (!user) throw new StoreError(404, 'not-found');
        const now = new Date();
        await db.collection('notifications').insertOne({ ...input, id: `admin_${randomUUID()}`, kind: 'admin', reason: 'A message from the Health Broget team.', route: '/app/notifications',
          date: localDateKey(now, 'UTC'), status: 'unread', pushStatus: 'pending', pushDueAt: now, pushAttempts: 0, pushExpiresAt: new Date(+now + 24 * 3600000), createdAt: now }, { session });
      });
    });
    res.status(201).json({ ok: true });
  });
  router.put('/reminder-settings', async (req, res) => {
    const { paused } = z.object({ paused: z.boolean() }).strict().parse(req.body);
    await audit(req, 'reminders.pause', 'system', () => db.collection('systemState').updateOne({ id: 'reminder-settings' }, { $set: { paused, updatedAt: new Date(), updatedBy: req.uid } }, { upsert: true }));
    res.json({ paused });
  });
  router.use((error, req, res, next) => {
    const mappings = { 'auth/user-not-found': [404, 'not-found'], 'auth/email-already-exists': [409, 'account-email-exists'], 'auth/invalid-email': [400, 'invalid-input'] };
    const mapped = mappings[error.code];
    next(mapped ? new StoreError(...mapped) : error);
  });
  return router;
}
