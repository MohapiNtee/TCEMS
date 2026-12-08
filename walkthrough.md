# Security Summary

**Reviewed Files**: 14
**Issues Resolved**: 8

### Issues Resolved
| Area | File | Line | What Was Happening | Impact | Status | How It Was Fixed |
|---|---|---|---|---|---|---|
| Gate Pass Lookup Filter | `server/phase2bRoutes.ts` | 876 | The QR/gate pass verification lookup interpolated raw query text into a compound `OR` filter expression without token format validation. | High | Fixed | Enforced strict token pattern validation (`TOKEN_LOOKUP_REGEX`) and replaced the compound `OR` filter with separate exact-match `.eq()` lookups. |
| Search Query Escaping | `server/phase2bRoutes.ts` | 21 | User-supplied search strings were passed into database pattern filters without stripping filter delimiter or wildcard characters. | Medium | Fixed | Added `sanitizeSearchTerm` to strip delimiters, quotes, backslashes, and wildcards across request, return, installation, inventory, and audit search routes (`server.ts`, `phase2bRoutes.ts`, `phase3Routes.ts`). |
| Draft Request Edit Validation | `server/phase2bRoutes.ts` | 417 | Updating a draft request (`PATCH /api/requests/:id`) skipped expected-return-date format checks, duplicate equipment type checks, and positive integer quantity checks present on creation. | Medium | Fixed | Mirrored `DATE_REGEX`, UUID checks, positive integer quantity validation, and duplicate line rejection on `PATCH /api/requests/:id`. |
| Spreadsheet Formula Injection | `server/reportExports.ts` | 326 | Excel header metadata and report cells did not consistently apply formula-prefix neutralization across every exported cell and summary card. | Medium | Fixed | Unified `neutralizeSpreadsheetFormula` across both CSV cells and all Excel titles, metadata rows, KPI summaries, headers, data cells, and footer text. |
| Unsafe Corporate Logo Inputs | `supabase/migrations/009_phase5_notifications_settings_hardening.sql` | 53 | Arbitrary URLs or `image/svg+xml` data URIs in system branding could allow script-capable images or non-HTTPS resources to load. | High | Fixed | Added `tcems_private.is_safe_logo_url` in PostgreSQL and matching validation in `phase5Routes.ts` and `BrandMark.tsx`, allowing only `https://`, `/assets/...`, or PNG/JPEG/WebP base64 data URLs. |
| Missing HTTP Security Headers | `server.ts` | 295 | Express exposed the default `X-Powered-By` header and lacked baseline browser hardening response headers. | Low | Fixed | Disabled `x-powered-by` and added `X-Content-Type-Options: nosniff`, `Referrer-Policy`, `X-DNS-Prefetch-Control`, and `Permissions-Policy` middleware. |
| Migration Reader Path Scope | `server.ts` | 342 | The setup guide migration file endpoint read files from disk by filename without an explicit resolved directory boundary check. | Low | Fixed | Combined the strict filename allowlist with a `path.resolve` confinement check verifying the file resides strictly inside `supabase/migrations/`. |
| Transitive Archive Dependency Notice | `package.json` | 1 | `bun audit` flagged upstream transitive advisories inside `exceljs@4.4.0` (`unzipper`, `glob`). | Low | Needs Follow-Up | Workbook ingestion in `server/inventoryImport.ts` parses strictly in memory (`workbook.xlsx.load(buffer)`), rejects non-`.xlsx`/`.csv` files, and caps uploads at 4 MB / 500 rows; monitor upstream `exceljs` releases for a patched update. |

### Safeguards Verified
| Area | File | How It's Protected |
|---|---|---|
| Secrets & Credentials | `server.ts` | `SUPABASE_SERVICE_ROLE_KEY`, SMTP credentials, Email API keys, and Slack Webhook/Bot tokens are read strictly on the server via `process.env` and never sent to the browser. |
| Role & Access Enforcement | `supabase/migrations/009_phase5_notifications_settings_hardening.sql` | PostgreSQL Row Level Security, trigger write-guards, and `requireRole` middleware restrict System Settings, Delivery Ledger, and Cleanup exclusively to active Administrators. |
| External Notification Outbound Requests | `server/notifications.ts` | Email API URLs are restricted to allowlisted HTTPS hosts (`api.resend.com`, `api.postmarkapp.com`, `api.sendgrid.com`), Slack webhooks must start with `https://hooks.slack.com/`, HTML email fields are escaped, and failures never block workflows. |
| Guarded Pre-Launch Cleanup | `supabase/migrations/009_phase5_notifications_settings_hardening.sql` | Requires active Administrator clearance, server-side and database validation of `DELETE_TEST_DATA_CONFIRMED`, and preserves departments, Administrators, settings, and immutable audit logs. |

## PoC Verification

### Gate Pass Verification Lookup Filter Manipulation
#### Summary
| Field | Value |
|---|---|
| Issue Type | Query Filter Manipulation |
| Impact | High |
| Affected File | `server/phase2bRoutes.ts:876` |
| Test Scenario | Authenticated GET to `/api/gate-passes/verify-lookup?token=TC-GP-1,status.eq.Issued` |

#### How It Was Fixed
Added strict alphanumeric token validation (`TOKEN_LOOKUP_REGEX = /^[A-Za-z0-9_-]{8,128}$/`) and replaced the interpolated `.or(...)` string with separate exact-match `.eq()` queries.

#### Step-by-Step Trace
| Step | What Happens in the Code | Outcome |
|---|---|---|
| 1 | Request reaches `/api/gate-passes/verify-lookup` at `server/phase2bRoutes.ts:859` | Active employee session verified |
| 2 | `TOKEN_LOOKUP_REGEX.test(rawToken)` at `server/phase2bRoutes.ts:876` rejects commas, dots, and filter operators | Rejected with HTTP 400 before any database query runs |
| 3 | Valid tokens (`TC-GP-000003`) pass regex and run parameterized `.eq('qr_verification_token', ...)` / `.eq('gate_pass_number', ...)` queries | **Handled Safely** |

#### Conclusion
**Fix Verified** — Compound filter syntax can no longer reach PostgREST because non-token characters are rejected at entry and queries use exact `.eq()` bindings.

---

### Spreadsheet Formula Injection in Exports
#### Summary
| Field | Value |
|---|---|
| Issue Type | CSV & Excel Formula Injection |
| Impact | Medium |
| Affected File | `server/reportExports.ts:326` |
| Test Scenario | Exporting a record whose `client_or_recipient` or `delivery_site` begins with `=HYPERLINK("http://example.com","Click")` |

#### How It Was Fixed
Extended `neutralizeSpreadsheetFormula` (prefixing leading `=`, `+`, `-`, `@`, tab, or carriage return characters with `'`) to all CSV cells as well as every Excel title, metadata banner, summary card, header, data cell, and footer.

#### Step-by-Step Trace
| Step | What Happens in the Code | Outcome |
|---|---|---|
| 1 | Report data reaches `generateReportCsv` or `generateReportExcel` in `server/reportExports.ts` | Export formatting begins |
| 2 | `neutralizeSpreadsheetFormula` checks `/^[\t\r ]*[=+\-@]/` at `server/reportExports.ts:326` | Formula prefix detected |
| 3 | Prepends `'`, writing `'=HYPERLINK(...)` into CSV and Excel cells (`server/reportExports.ts:520`) | **Handled Safely** |

#### Conclusion
**Fix Verified** — Spreadsheet applications treat the exported string as literal text rather than an executable formula.

---

### Unsafe SVG / JavaScript URL in Corporate Logo Branding
#### Summary
| Field | Value |
|---|---|---|
| Issue Type | Unsafe Image URI / Stored Script Vector |
| Impact | High |
| Affected File | `supabase/migrations/009_phase5_notifications_settings_hardening.sql:53` |
| Test Scenario | Saving `company_logo_url = "data:image/svg+xml;base64,PHN2ZyBvbmxvYWQ9YWxlcnQoMSk+"` or `"javascript:alert(1)"` via `PATCH /api/admin/settings` |

#### How It Was Fixed
Enforced allowlisted raster formats (`https://...`, `/assets/...`, or `data:image/(png|jpeg|jpg|webp);base64,...`) in `server/phase5Routes.ts`, PostgreSQL `tcems_private.is_safe_logo_url`, and client rendering in `src/components/BrandMark.tsx`.

#### Step-by-Step Trace
| Step | What Happens in the Code | Outcome |
|---|---|---|
| 1 | Payload arrives at `PATCH /api/admin/settings` in `server/phase5Routes.ts` | Logo format validation runs |
| 2 | Server rejects any SVG data URI or `javascript:` URI with HTTP 400; PostgreSQL `update_system_settings_phase5` independently rejects non-matching URIs via `tcems_private.is_safe_logo_url` | Blocked at API and database layers |
| 3 | Even on render, `src/components/BrandMark.tsx:21` falls back to the built-in geometric vector mark for any non-matching URL | **Handled Safely** |

#### Conclusion
**Fix Verified** — Active scripts or SVG payloads cannot be persisted or rendered through the corporate logo setting.

---

### Draft Request Update Validation Parity
#### Summary
| Field | Value |
|---|---|
| Issue Type | Incomplete Input Validation on Update |
| Impact | Medium |
| Affected File | `server/phase2bRoutes.ts:417` |
| Test Scenario | Sending `PATCH /api/requests/:id` with malformed `expected_return_date: "not-a-date"` or `requested_quantity: 0` |

#### How It Was Fixed
Aligned `PATCH /api/requests/:id` validation (`server/phase2bRoutes.ts:417-449`) with `POST /api/requests`, enforcing `DATE_REGEX`, mandatory return date checks, UUID equipment type validation, positive integer quantities, and duplicate line prevention.

#### Step-by-Step Trace
| Step | What Happens in the Code | Outcome |
|---|---|---|
| 1 | Request reaches `PATCH /api/requests/:id` at `server/phase2bRoutes.ts:388` | Active employee session verified |
| 2 | `DATE_REGEX.test(expectedReturnDate)` and line integer/UUID checks at `server/phase2bRoutes.ts:417-449` fail on malformed values | Rejected with HTTP 400 before RPC execution |
| 3 | Valid requests proceed cleanly to `update_equipment_request_draft` | **Handled Safely** |

#### Conclusion
**Fix Verified** — Draft edits now enforce the same structural and integrity rules as initial request creation.
