import { onSchedule } from 'firebase-functions/v2/scheduler';
import { defineSecret, defineString } from 'firebase-functions/params';
import { initializeApp, getApps } from 'firebase-admin/app';
import { getMessaging } from 'firebase-admin/messaging';
import { connectDatabase } from './mongo/database.js';
import { scheduledReminders } from './push.js';
const mongoUri = defineSecret('HEALTH_MONGODB_URI');
const mongoName = defineString('HEALTH_MONGODB_DATABASE', { default: 'health_broget' });
let database;
export const healthReminders = onSchedule({ schedule: 'every 5 minutes', region: 'us-central1',
  timeoutSeconds: 300, memory: '512MiB', maxInstances: 1, concurrency: 1, retryCount: 0, secrets: [mongoUri] }, async () => {
  const app = getApps()[0] ?? initializeApp();
  database ??= connectDatabase({ uri: mongoUri.value(), database: mongoName.value() }).catch(error => { database = undefined; throw error; });
  try { await scheduledReminders(await database, getMessaging(app)); }
  catch { console.error(JSON.stringify({ event: 'scheduled_reminders_failed' })); throw new Error('Scheduled reminders failed'); }
});
