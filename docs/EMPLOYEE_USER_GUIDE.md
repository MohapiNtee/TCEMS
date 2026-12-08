# TCEMS Employee User Guide

This guide explains how T-Connect teams use **TCEMS** across daily equipment workflows.

---

## 1. Signing In & Navigation
- Sign in with your corporate email and password created by your Administrator.
- Use the collapsible left sidebar (or mobile menu button) to open modules authorized for your role.
- Click the **Notification Bell** in the top bar anytime to view workflow updates and jump directly to requests, gate passes, or returns requiring attention.

---

## 2. Requesting Equipment (`Requester` & Any Active Employee)
1. Go to **Equipment Requests → New Request**.
2. Select **Client / Recipient**, **Delivery Site**, **Account / Contract Ref**, **Commercial Status** (`Trial`, `Rental`, `Contract`, or `N/A`), **Purpose**, and **Expected Return Date** (mandatory for `Trial`, `Rental`, and `Temporary Deployment`).
3. Add one or more equipment types and quantities, then **Save Draft** or **Submit Request**.
4. Track sequential progress:
   - **Submitted** → `Stock Controller` verifies & reserves exact warehouse stock
   - **Pending Finance Approval** → `Finance Manager` reviews & approves
   - **Pending MD Approval** → `Managing Director` grants final release authorization and generates the **Digital Gate Pass**
   - **Ready for Release** → Present the Digital Gate Pass at the physical gate for `Security Officer` exit verification

> Modifying a submitted/approved request reopens it to `Draft`, releases any prior stock reservations, and restarts approvals cleanly.

---

## 3. Warehouse Intake & Verification (`Stock Controller`)
- Manage equipment types, categories, and physical stock in **Inventory & Stock** (single intake, serialized Starlink/Router entries, or `.csv`/`.xlsx` bulk import).
- Verify incoming **Equipment Requests** to assign exact serialized items or quantity batches into **Reserved** state.
- On equipment return, inspect items in **Equipment Returns → Confirm Warehouse Receipt**, splitting quantities across **Available**, **Under Maintenance**, and **Faulty** buckets with individual conditions and storage locations.

---

## 4. Gate Security Verification (`Security Officer`)
- In **Digital Gate Passes**, scan or paste the QR verification token (or search the Gate Pass number) to inspect authorized equipment, verify collector ID & vehicle details, and record **Gate Exit Release**.
- On return arrival, verify physical units and serials in **Equipment Returns → Record Security Gate Entry**.

---

## 5. Field Commissioning (`Technician`)
- In **Installations**, open released allocations to record site installation location, activation dates, outcome (`Completed & Activated`, `Installed - Pending Activation`, or `Partially Commissioned`), and download the PDF Installation Record.

---

## 6. Returning Equipment (`Requester` or `Technician`)
1. Open **Equipment Returns → Initiate Return** (or click **Initiate Return** directly from **Outstanding Equipment**).
2. Select the released/installed equipment, quantity to return, reported condition, returner contact details, and submit.
3. Deliver equipment to Security for Gate Entry Verification, followed by Stock Controller warehouse inspection. Download the signed PDF Return Acknowledgement anytime.
