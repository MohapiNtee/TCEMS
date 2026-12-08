# TCEMS Administrator Onboarding Guide

Welcome to the **T-Connect Equipment Management System (TCEMS)**. As an **Administrator**, you govern employee access, departments, system branding, timezone, notification delivery, and audit oversight.

---

## 1. Initial Sign-In & Profile Check
1. Sign in at your TCEMS URL with the bootstrap Administrator email and password.
2. Open **My Profile** to verify your Employee ID, designation, and department.

---

## 2. Configure System Settings & Branding
Navigate to **System Settings** (visible only to Administrators):
1. **Branding & Localization**:
   - Set **Company Name**, **Short Name**, **Contact Email**, **Phone**, and **Address**.
   - Optionally enter a **Company Logo URL** (`https://...`, `/assets/...`, or PNG/JPG/WebP base64 data URL — SVG logos are disallowed for security) and toggle **Include logo on printed documents & exports**.
   - Verify **System Timezone** (default: `Africa/Maseru`) and **Date Format**.
   - Customize PDF **Header Subtitle** and **Footer Text**.
2. **Notifications & Escalations**:
   - Inspect live server channel readiness for **Email** and **Slack** (credentials are configured safely via server environment variables).
   - Enable or disable global **Email Notifications** and **Slack Notifications**, configure **Overdue Reminder Frequency** and **Escalation Window**, and adjust the per-event delivery matrix.
   - Click **Send Test Notification** to verify real external delivery and inspect outcomes in the **Delivery Ledger** tab.

---

## 3. Set Up Departments
Open **Departments**:
- Create or verify all corporate departments (e.g., `NET-OPS`, `FIELD-TECH`, `IT-SYS`, `FIN`, `EXEC`, `SEC`, `WH-OPS`).
- Every department in TCEMS is automatically permitted to request equipment (`can_request_equipment = true`).

---

## 4. Register Corporate Employees & Assign Roles
Open **Employees → Register Employee**:
- Enter Employee ID, Full Name, Corporate Email, Department, Designation, and Role (`Administrator`, `Requester`, `Technician`, `Stock Controller`, `Finance Manager`, `Managing Director`, or `Security Officer`).
- Choose either **Invite via Email** or **Set Initial Strong Password**.
- Never share accounts across staff; if an employee leaves or changes clearance, **Deactivate** their account or update their role immediately (changes sync to auth, database RLS, and audit logs).

---

## 5. Production Cutover Checklist
Before launching live operations:
- Confirm all real warehouse stock is entered or imported in **Inventory & Stock**.
- If staging/trial records exist and need clearing before launch, follow `docs/TEST_DATA_CLEANUP_RUNBOOK.md` using **System Settings → Data Readiness & Cleanup**.
- Review **Audit Logs** to verify clean operational posture.
