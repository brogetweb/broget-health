import { z } from 'zod';
import { activeOwner } from './users.js';
import { localDateKey, timeZoneSchema } from '../calendar.js';
import { StoreError } from './errors.js';
export function waterStore(database) {
  const { db } = database;
  return {
    async day(userId, date) {
      const entries = await db.collection('waterEntries').find({ userId, date }, { projection: { _id: 0 } }).sort({ recordedAt: -1, id: -1 }).limit(100).toArray();
      return { date, totalMl: entries.reduce((sum, entry) => sum + entry.ml, 0), entries };
    },
    async add(userId, raw) {
      const value = z.object({ id: z.string().uuid(), ml: z.number().int().min(50).max(2000), recordedAt: z.iso.datetime({ offset: true }), timeZone: timeZoneSchema }).strict().parse(raw);
      const when = new Date(value.recordedAt);
      if (when < new Date('2020-01-01') || when > new Date(Date.now() + 300000)) throw new StoreError(400, 'invalid-input');
      await database.transaction(async (db, session) => {
        await activeOwner(db, session, userId);
        if (await db.collection('waterEntries').findOne({ userId, id: value.id }, { session })) return;
        const state = await db.collection('reportState').findOne({ userId }, { session });
        const date = localDateKey(when, state?.timeZone ?? value.timeZone);
        if (await db.collection('waterEntries').countDocuments({ userId, date }, { session }) >= 100) throw new StoreError(429, 'daily-limit');
        await db.collection('waterEntries').insertOne({ ...value, userId, date, recordedAt: when, createdAt: new Date() }, { session });
        await db.collection('engagementEvents').insertOne({ userId, id: `water_${value.id}`, type: 'water_logged', subjectId: value.id, date, createdAt: new Date() }, { session });
      });
    },
    async remove(userId, id) {
      z.string().uuid().parse(id);
      await database.transaction(async (db, session) => {
        await activeOwner(db, session, userId);
        await db.collection('waterEntries').deleteOne({ userId, id }, { session });
      });
    },
  };
}
