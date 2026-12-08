# TCEMS Role & Permission Matrix

All permissions below are enforced at both the **Express API** and **PostgreSQL Row Level Security (RLS)** layers.

| Capability / Module | Administrator | Requester | Technician | Stock Controller | Finance Manager | Managing Director | Security Officer |
|---|:---:|:---:|:---:|:---:|:---:|:---:|:---:|
| **Employees & Roles (Create/Edit/Deactivate)** | Full | — | — | — | — | — | — |
| **Departments (Create/Edit)** | Full | Read | Read | Read | Read | Read | Read |
| **System Settings (Branding/Notifications/Cleanup)** | Full | — | — | — | — | — | — |
| **Audit Logs** | Read | — | — | — | — | — | Read |
| **Inventory (Create/Receive/Bulk Import)** | Config | — | — | Full | — | — | — |
| **Inventory (View Full Stock & Passports)** | Read | Requestable Only | Read | Full | Read | Read | Read (Passports) |
| **Submit / Reopen / Cancel Own Requests** | Yes | Yes | Yes | Yes | Yes | Yes | Yes |
| **Stock Verification & Reservation** | — | — | — | **Approve / Reject** | — | — | — |
| **Finance Approval (Stage 1)** | — | — | — | — | **Approve / Reject** | — | — |
| **MD Final Release & Gate Pass Issuance (Stage 2)** | — | — | — | — | — | **Approve / Reject** | — |
| **Digital Gate Pass Exit Verification & Void** | Read | Read Own | Read Own | Read | Read | Read | **Verify Exit / Void** |
| **Field Installation & Activation Close-out** | Read | Read Own | **Record / Update** | Read | Read | Read | — |
| **Initiate Equipment Return** | Yes | Own/Dept | Yes | — | — | — | — |
| **Security Return Gate Entry Verification** | Read | — | — | — | — | — | **Verify Entry** |
| **Stock Return Receipt & Discrepancy Resolution** | — | — | — | **Confirm / Resolve** | — | — | — |
| **Completed Return & Discrepancy Alerts** | — | Initiator | Initiator | Yes | **Alert Only** | **Alert Only** | — |
| **Management Dashboard & Analytics** | Full | Role View | Role View | Full Warehouse | Full Executive | Full Executive | Gate View |
| **Reports Center & CSV/Excel/PDF Exports** | Full (All 7) | — | — | Operational | All Operational | Full (All 7) | Gate & Audit |
| **Full Collector / Returner National ID View** | Yes (Audit) | Masked | Masked | Masked | Masked | Masked | **Full** |

> **Governance Rule**: Finance Managers and the Managing Director perform sequential release approvals (`Finance → MD`) and receive completed-return/discrepancy notifications, but **cannot** approve or confirm equipment returns.
