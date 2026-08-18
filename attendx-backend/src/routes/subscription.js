// src/routes/subscription.js
// Read-only subscription/trial status for the logged-in admin (or the
// employee's parent admin). Razorpay billing/upgrade endpoints will be
// added here later — this route only reports current status for now.

const express = require('express');
const router = express.Router();
const User = require('../models/User');
const { authenticate } = require('../middleware/auth');

router.get('/status', authenticate, async (req, res) => {
  try {
    const me = await User.findById(req.user.userId, 'role admin_id subscription');
    if (!me) return res.status(404).json({ error: 'User not found.' });

    // Employees don't have their own subscription — show their admin's plan.
    const adminId = me.role === 'admin' ? me._id : me.admin_id;
    const adminDoc = await User.findById(adminId, 'subscription companyName');
    if (!adminDoc) return res.status(404).json({ error: 'Admin/company not found.' });

    const sub = adminDoc.subscription || {};
    const now = new Date();

    let daysRemaining = null;
    let status = sub.status || 'trial';

    if (status === 'trial' && sub.trial_ends_at) {
      const msLeft = new Date(sub.trial_ends_at).getTime() - now.getTime();
      daysRemaining = Math.max(0, Math.ceil(msLeft / (24 * 60 * 60 * 1000)));
      if (msLeft <= 0) status = 'expired';
    } else if (status === 'active' && sub.end_date) {
      const msLeft = new Date(sub.end_date).getTime() - now.getTime();
      daysRemaining = Math.max(0, Math.ceil(msLeft / (24 * 60 * 60 * 1000)));
      if (msLeft <= 0) status = 'expired';
    }

    const currentEmployeeCount = await User.countDocuments({ admin_id: adminId, role: 'employee' });

    return res.json({
      companyName:    adminDoc.companyName || '',
      planName:       sub.plan_name || 'free',
      status,                                  // 'trial' | 'active' | 'expired' | 'cancelled'
      daysRemaining,                           // null if not applicable (e.g. cancelled plan with no dates)
      trialEndsAt:    sub.trial_ends_at || null,
      subscriptionEndsAt: sub.end_date || null,
      maxEmployees:   sub.max_employees ?? 5,
      currentEmployeeCount,
      autoRenew:      sub.auto_renew ?? true,
    });
  } catch (err) {
    return res.status(500).json({ error: err.message });
  }
});

module.exports = router;
