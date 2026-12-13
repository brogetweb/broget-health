import { migrationConfig } from './migration_config.js';
import { firebaseIdentity } from './identity.js';
import { connectDatabase } from './mongo/database.js';
import { randomUUID } from 'node:crypto';
const email = process.argv[process.argv.indexOf('--email') + 1];
if (!process.argv.includes('--email') || !email?.includes('@')) throw new Error('Usage: node --env-file=.env.migration.local src/bootstrap-admin.js --email YOUR_VERIFIED_ACCOUNT_EMAIL');
const config = migrationConfig(process.env), identity = firebaseIdentity(config.firebase);
const user = await identity.auth.getUserByEmail(email);
if (!user.emailVerified || user.disabled) throw new Error('Sign up, verify this account email, and ensure the account is enabled first.');
const database = await connectDatabase(config.mongo);
try {
  await database.transaction(async (db, session) => {
    await db.collection('systemState').updateOne({ id: 'admin-role-lock' }, { $inc: { revision: 1 } }, { upsert: true, session });
    if (await db.collection('users').findOne({ userId: user.uid, $or: [{ deleting: true }, { disabled: true }] }, { session })) throw new Error('The selected account is unavailable.');
    if (await db.collection('adminAccounts').countDocuments({ enabled: true, $or: [{ userId: { $ne: user.uid } }, { bootstrap: { $ne: true } }] }, { session }) > 0) throw new Error('A super-admin already exists. Use the secured portal to manage additional roles.');
    await db.collection('adminAccounts').updateOne({ userId: user.uid }, { $setOnInsert: { userId: user.uid, enabled: true, bootstrap: true, createdAt: new Date() } }, { session, upsert: true });
  });
  await identity.auth.setCustomUserClaims(user.uid, { ...user.customClaims, superAdmin: true });
  await database.db.collection('adminAudit').insertOne({ id: randomUUID(), actorId: 'bootstrap-cli', targetId: user.uid, action: 'role.bootstrap', status: 'completed', createdAt: new Date() });
  console.log('First super-admin configured. Sign out and back in, then open /admin.');
} finally { await database.close(); }
