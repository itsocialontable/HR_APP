// src/utils/salaryPdf.js — Generates a Salary Slip PDF as an in-memory Buffer
// No files are ever written to disk — the PDF is streamed straight from
// memory whenever /api/salary/records/:id/pdf is requested.

const PDFDocument = require('pdfkit');

function money(n) {
  const v = parseFloat(n || 0);
  return `Rs. ${v.toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
}

function monthLabel(month) {
  if (!month) return '';
  const [y, m] = month.split('-').map(Number);
  const names = ['January','February','March','April','May','June','July','August','September','October','November','December'];
  return `${names[m - 1] || ''} ${y}`;
}

/**
 * Builds a salary-slip PDF and resolves with a Buffer.
 * @param {Object} record   Plain object of the SalaryRecord (mongoose .toObject())
 * @param {Object} employee { name, dept, designation }
 * @param {Object} company  { companyName }
 */
function generateSalaryPdfBuffer(record, employee = {}, company = {}) {
  return new Promise((resolve, reject) => {
    try {
      const doc = new PDFDocument({ size: 'A4', margin: 50 });
      const chunks = [];
      doc.on('data', (c) => chunks.push(c));
      doc.on('end', () => resolve(Buffer.concat(chunks)));
      doc.on('error', reject);

      const companyName = company.companyName || 'AttendX';

      // ── Header ──────────────────────────────────────────────
      doc.fontSize(20).fillColor('#1a73e8').text(companyName, { align: 'center' });
      doc.moveDown(0.2);
      doc.fontSize(13).fillColor('#333').text('Salary Slip', { align: 'center' });
      doc.fontSize(10).fillColor('#666').text(monthLabel(record.month), { align: 'center' });
      doc.moveDown(1);
      doc.strokeColor('#e0e0e0').moveTo(50, doc.y).lineTo(545, doc.y).stroke();
      doc.moveDown(1);

      // ── Employee info ───────────────────────────────────────
      doc.fontSize(11).fillColor('#000');
      const infoLeftX = 50, infoRightX = 300;
      let y = doc.y;
      doc.font('Helvetica-Bold').text('Employee Name:', infoLeftX, y, { continued: false });
      doc.font('Helvetica').text(employee.name || '-', infoLeftX + 110, y);
      doc.font('Helvetica-Bold').text('Department:', infoRightX, y);
      doc.font('Helvetica').text(employee.dept || '-', infoRightX + 90, y);

      y += 20;
      doc.font('Helvetica-Bold').text('Designation:', infoLeftX, y);
      doc.font('Helvetica').text(employee.designation || '-', infoLeftX + 110, y);
      doc.font('Helvetica-Bold').text('Pay Period:', infoRightX, y);
      doc.font('Helvetica').text(monthLabel(record.month), infoRightX + 90, y);

      doc.moveDown(3);
      doc.strokeColor('#e0e0e0').moveTo(50, doc.y).lineTo(545, doc.y).stroke();
      doc.moveDown(1);

      // ── Attendance summary ──────────────────────────────────
      doc.font('Helvetica-Bold').fontSize(12).text('Attendance Summary', 50, doc.y);
      doc.moveDown(0.5);

      const attRows = [
        ['Working Days', record.total_working_days],
        ['Present Days', record.present_days],
        ['Half Days', record.half_days],
        ['Absent Days', record.absent_days],
        ['Late Days', record.late_days],
        ['Approved Leave Days', record.approved_leave_days],
        ['Unpaid Leave Days', record.unpaid_leave_days],
      ];
      doc.font('Helvetica').fontSize(10);
      attRows.forEach(([label, value]) => {
        const rowY = doc.y;
        doc.text(label, 60, rowY);
        doc.text(String(value ?? 0), 300, rowY);
        doc.moveDown(0.6);
      });

      doc.moveDown(0.5);
      doc.strokeColor('#e0e0e0').moveTo(50, doc.y).lineTo(545, doc.y).stroke();
      doc.moveDown(1);

      // ── Earnings & Deductions ────────────────────────────────
      doc.font('Helvetica-Bold').fontSize(12).text('Earnings & Deductions', 50, doc.y);
      doc.moveDown(0.5);

      const colLabelX = 60, colValueX = 350;
      function row(label, value, bold = false) {
        const rowY = doc.y;
        doc.font(bold ? 'Helvetica-Bold' : 'Helvetica').fontSize(10);
        doc.text(label, colLabelX, rowY);
        doc.text(value, colValueX, rowY, { width: 195, align: 'right' });
        doc.moveDown(0.6);
      }

      row('Basic Salary', money(record.basic_salary));
      if (record.bonus)            row('Bonus (+)', money(record.bonus));
      if (record.overtime_amount)  row('Overtime (+)', money(record.overtime_amount));
      if (record.other_addition)   row('Other Addition (+)', money(record.other_addition));

      doc.moveDown(0.3);
      if (record.absent_deduction)       row('Absent Deduction (-)', money(record.absent_deduction));
      if (record.half_day_deduction)     row('Half-Day Deduction (-)', money(record.half_day_deduction));
      if (record.unpaid_leave_deduction) row('Unpaid Leave Deduction (-)', money(record.unpaid_leave_deduction));
      if (record.pf)                     row('PF (-)', money(record.pf));
      if (record.tds)                    row('TDS (-)', money(record.tds));
      if (record.other_deduction)        row('Other Deduction (-)', money(record.other_deduction));

      doc.moveDown(0.5);
      doc.strokeColor('#999').moveTo(50, doc.y).lineTo(545, doc.y).stroke();
      doc.moveDown(0.7);

      doc.fontSize(13);
      row('NET SALARY', money(record.net_salary), true);

      if (record.notes) {
        doc.moveDown(1);
        doc.font('Helvetica-Bold').fontSize(10).text('Notes:', 50, doc.y);
        doc.font('Helvetica').fontSize(10).text(record.notes, 50, doc.y);
      }

      // ── Footer ──────────────────────────────────────────────
      doc.moveDown(3);
      doc.fontSize(8).fillColor('#999')
        .text('This is a computer-generated salary slip and does not require a signature.', 50, doc.y, { width: 495, align: 'center' });
      doc.text(`Generated on ${new Date().toLocaleString('en-IN', { timeZone: 'Asia/Kolkata' })}`, 50, doc.y, { width: 495, align: 'center' });

      doc.end();
    } catch (err) {
      reject(err);
    }
  });
}

module.exports = { generateSalaryPdfBuffer };
