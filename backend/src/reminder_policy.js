import { z } from 'zod';
const hour = z.number().int().min(0).max(23);
export const reminderPreferencesSchema = z.object({
  mealReminders: z.boolean().default(true), movementReminders: z.boolean().default(false),
  mealHour: hour.default(20), movementHour: hour.default(17), quietStart: hour.default(22), quietEnd: hour.default(8),
  breakfastHour: hour.default(8), lunchHour: hour.default(13), snackHour: hour.default(16),
  breakfast: z.boolean().default(true), lunch: z.boolean().default(true), dinner: z.boolean().default(true), snack: z.boolean().default(false),
  mealDelayMinutes: z.number().int().min(0).max(120).default(30),
  waterReminders: z.boolean().default(false), waterGoalMl: z.number().int().min(500).max(5000).default(2000),
  waterIntervalMinutes: z.number().int().min(60).max(360).default(120),
  journalReminders: z.boolean().default(false), journalHour: hour.default(21),
  weeklyReports: z.boolean().default(false), weeklyHour: hour.default(10), dailyLimit: z.number().int().min(1).max(12).default(10),
}).strict();
export const defaultReminders = Object.freeze(reminderPreferencesSchema.parse({}));
export function isQuiet(hour, start, end) {
  return start === end ? false : start < end ? hour >= start && hour < end : hour >= start || hour < end;
}
export function reminderCandidates({ enabled, preferences, today, hour, minute = 0, summary, health, waterMl = 0, lastWaterAt, now = new Date(), weekday = 0 }) {
  const p = reminderPreferencesSchema.parse(preferences);
  if (!enabled || isQuiet(hour, p.quietStart, p.quietEnd)) return [];
  const result = [], minutes = hour * 60 + minute;
  const due = scheduled => minutes >= scheduled && minutes < scheduled + 60;
  const add = (suffix, kind, title, body, reason, route) => result.push({ id: `${today}_${suffix}`, kind, title, body, reason, route });
  if (p.mealReminders) for (const [meal, scheduled] of [['breakfast', p.breakfastHour], ['lunch', p.lunchHour], ['snack', p.snackHour], ['dinner', p.mealHour]]) {
    if (p[meal] && due(scheduled * 60 + p.mealDelayMinutes) && !(summary?.mealTypes?.[meal] > 0)) {
      const goal = ({ lose: 'your weight-loss routine', gain: 'your weight-gain routine', maintain: 'your maintenance routine' })[health?.goal] ?? 'your nutrition routine';
      add(meal === 'dinner' ? 'meal' : meal, 'meal_log', `Your ${meal} journal`,
        `No ${meal} entry is recorded. If you have eaten, log it to help review ${goal}.`,
        `No ${meal} log at your chosen time. A missing log does not mean you have not eaten.`, '/app/meals');
    }
  }
  if (p.waterReminders && waterMl < p.waterGoalMl && (!lastWaterAt || now - new Date(lastWaterAt) >= p.waterIntervalMinutes * 60000)) {
    add(`water_${Math.floor(minutes / p.waterIntervalMinutes)}`, 'water', 'A moment for water',
      `You have logged ${waterMl} ml of your chosen ${p.waterGoalMl} ml goal. If appropriate for you, drink some water and record it.`,
      'Based on logged water and your chosen interval. Follow any clinician-directed fluid limits.', '/app/water');
  }
  if (p.movementReminders && !health?.specialCare && health?.age >= 18 && due(p.movementHour * 60)) add('movement', 'movement', 'Your optional movement break',
    'If comfortable and safe, take a gentle movement break that suits your day.', 'A chosen routine reminder; activity is not measured and this is not compensation for eating.', '/app');
  if (p.journalReminders && due(p.journalHour * 60)) add('journal', 'journal', 'Review your day', 'Take a moment to review your food and water journal, if you would like.', 'Your chosen evening review time.', '/app/reports');
  if (p.weeklyReports && weekday === 1 && due(p.weeklyHour * 60)) add('weekly', 'weekly', 'Your weekly nutrition review', 'Your recorded meals and water are ready to review. Open your reports to see your patterns.', 'Your chosen Monday report reminder.', '/app/reports');
  return result;
}
