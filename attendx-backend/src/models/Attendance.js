// src/models/Attendance.js
const mongoose = require('mongoose');

const attendanceSchema = new mongoose.Schema({
  _id:                { type: String, required: true },
  user_id:            { type: String, required: true, ref: 'User' },
  date:               { type: String, required: true },    // YYYY-MM-DD
  check_in:           { type: String, default: null },     // HH:MM
  check_out:          { type: String, default: null },
  lunch_in:           { type: String, default: null },
  lunch_out:          { type: String, default: null },
  break_in:           { type: String, default: null },     // Separate break (not lunch) — no fixed timing, just counted
  break_out:          { type: String, default: null },
  net_mins:           { type: Number, default: 0 },
  break_mins:         { type: Number, default: 0 },     // Total of all "break" (non-lunch) sessions, in minutes
  lunch_mins:         { type: Number, default: 0 },     // Total of all lunch sessions, in minutes
  is_late:            { type: Boolean, default: false },
  is_half_day:        { type: Boolean, default: false },
  status:             { type: String, enum: ['present', 'half_day', 'absent'], default: 'present' },
  checkin_location:   { type: String, default: null },
  checkout_location:  { type: String, default: null },
  lunch_in_location:  { type: String, default: null },
  lunch_out_location: { type: String, default: null },
  break_in_location:  { type: String, default: null },
  break_out_location: { type: String, default: null },
}, {
  timestamps: false,
  versionKey: false,
  _id: false,
});

// Unique constraint: one record per user per date
attendanceSchema.index({ user_id: 1, date: 1 }, { unique: true });
attendanceSchema.index({ date: 1 });

module.exports = mongoose.model('Attendance', attendanceSchema);
