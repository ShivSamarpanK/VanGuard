# VanGuard — Frontend Handoff (specification only)

**Status: BUILT (Prompt 4, 2026-10-22, owner approval: "build the entire frontend").** This was the specification; the implementation follows it, with the deviations recorded in [IMPLEMENTATION_AUDIT.md](IMPLEMENTATION_AUDIT.md) entry P4-T1 (notably: `GET /analysts` list page holds the "Add analyst" form; failed POSTs re-render the page holding the form). Kept below as the reference spec.

## 1. How the frontend plugs in

- The routes already exist. Each GET route currently returns JSON. The frontend phase replaces `page({...})` in `backend/app.py` with `render_template("<page>.html", **data)` using **the same keys** that the JSON returns today (listed below). Routes, routine calls and POST handlers stay as they are.
- POST handlers already do Post/Redirect/Get (303) and set flash messages. On error they return `{"error": ...}` with 400/404/409/500. In the frontend phase, a failed form POST should re-render the form page with the error text and the user's input kept.
- Every form must include `<input type="hidden" name="csrf_token" value="{{ csrf_token }}">`, or the POST is rejected with 400.
- **No business data may come from anywhere except the routes below.** No hard-coded numbers, sample rows or placeholder metrics. An empty database shows real empty states.
- New GET routes needed **only** to show forms, all requiring approval at build time:
  - `GET /transactions/new` (Section 10): renders the form plus a server-generated one-time `reference_code` (`secrets.token_hex(8)`) in a hidden field, so a double submit becomes a harmless replay.
  - The pick-lists for that form come from `GET /accounts` and `GET /merchants` (routines `fn_get_accounts`, `fn_get_merchants`).
  - **Open question:** where the "Add analyst" form lives. No analyst page was approved; `POST /analysts` redirects to `/`.

## 2. Pages, data and actions

| Page | Route (data keys) | Shows | Actions (form → route → routine) |
|---|---|---|---|
| **Dashboard** | `GET /` (`summary`, `recent_transactions`, `recent_alerts`, `risk_distribution`) | 6 counts (total, assessed, suspicious = HIGH+CRITICAL, open alerts, unresolved high/critical alerts, open cases). Risk distribution as a simple 5-row table or plain horizontal bars. The 10 most recent transactions and alerts. | Links only |
| **Transactions** | `GET /transactions?status&level&from&to&page` (`items`, `page`, `page_size`, `filters`) | Table: ID, time, sender → receiver account numbers, amount + currency, type, status, level badge, score | Filter form (GET). Search box → `GET /transactions/search?q=` (`fn_search_transactions`). Pagination (page size 25; "Next" only when 25 rows came back). |
| **New transaction** | `GET /transactions/new` *(to add)* | Form: sender and receiver account (select), merchant (optional select), amount, currency (default INR), type (**TRANSFER / PAYMENT only**), time (optional), status (default PENDING), hidden reference_code | `POST /transactions/new` → `sp_process_transaction` → redirect to the detail page |
| **Transaction detail** | `GET /transactions/<id>` (`transaction`, `signals`) | Parties (account numbers and customer names), amount, status, assessment (score, level, primary pattern, version, assessed time, notes such as "AMOUNT_ANOMALY not evaluated…"), link to the alert if any, signals table (rule, contribution, description, evidence summary) | — |
| **Alerts** | `GET /alerts?status&severity&page` (`items` …) | Table: ID, created, title, severity badge, status badge, score, case link | Filters. Search → `GET /alerts/search?q=` (`fn_search_alerts`). |
| **Alert detail** | `GET /alerts/<id>` (`alert`, `evidence`, `history`, `analysts`) | Alert summary, transaction link, evidence table (type, source transaction, description; evidence_data as a small `<details>` block), status history (old → new, when, by whom, reason) | **Change status:** select new_status, analyst (optional), remarks → `POST /alerts/<id>/status` → `sp_update_alert_status`. **Open case** (only if `alert.case_id` is null; otherwise link to the case): analyst (active list), priority, summary → `POST /alerts/<id>/case` → `sp_create_investigation_case`. |
| **Cases** | `GET /cases?status&priority&assigned_to&page` (`items` …) | Table: case ID, opened, priority, status, alert title/severity, assignee | Filters |
| **Case detail** | `GET /cases/<id>` (`case`, `actions`, `analysts`) | Case summary, alert and transaction links, chronological action log | **Assign:** analyst + performed_by + remarks → `POST /cases/<id>/assign` (`sp_assign_analyst`). **Add note:** analyst, type (TRANSACTION_REVIEWED / EVIDENCE_ADDED / NOTE_ADDED / OTHER), remarks → `POST /cases/<id>/actions` (`sp_add_investigation_action`). **Change status:** new_status, analyst, remarks → `POST /cases/<id>/status` (`sp_update_case_status`). Hide all three forms when the case is CLOSED. |
| **Customers** | `GET /customers?page` (`items`) | Table: name, email, phone, status, number of accounts | **Add customer:** full_name, email, phone → `POST /customers` (`sp_create_customer`) |
| **Accounts** | `GET /accounts?customer_id&page` (`items`, `filters`) | Table: account number, type, currency, balance, status, customer | **Add account:** customer (select), account_number, type, currency, opening balance → `POST /accounts` (`sp_create_account`) |
| **Merchants** | `GET /merchants?page` (`items`) | Table: name, category, status | **Add merchant** → `POST /merchants` (`sp_create_merchant`) |

## 3. Form rules (client side = convenience only; the database is the authority)

Use HTML attributes, with no JS validation library:
- `required` on required fields;
- `type="number" step="0.01" min="0.01"` for amount;
- `min="0"` for opening balance;
- `maxlength` that matches the column (name 150, email 254, phone 20, account number 34, reference 100);
- `<select>` for every fixed list (statuses, levels, priorities, types, roles).

Only offer status transitions the database allows:

| Current alert status | Allowed next |
|---|---|
| OPEN | UNDER_REVIEW, ESCALATED, CLOSED |
| UNDER_REVIEW | ESCALATED, RESOLVED, CLOSED |
| ESCALATED | UNDER_REVIEW, RESOLVED, CLOSED |
| RESOLVED | UNDER_REVIEW, CLOSED |
| CLOSED | — (hide the form) |

| Current case status | Allowed next |
|---|---|
| OPEN | IN_PROGRESS, CLOSED |
| IN_PROGRESS | OPEN, CLOSED |
| CLOSED | — (hide the forms) |

The same rules are enforced by the database (409 otherwise), so the UI list is only a convenience.

## 4. States and messages

| State | What to show |
|---|---|
| Empty list (real empty DB) | A plain sentence in the table area, e.g. "No transactions recorded yet." Never placeholder rows. |
| Flash messages (`messages`: category `success` / `info` / `warning`) | One message area at the top of `<main>`, `role="status"`. Use the text exactly as given. |
| 400 / 409 form error | Re-render the form with the `error` text above it (`role="alert"`) and keep what the user typed. |
| 404 | A simple "Not found" page with a link back to the list. |
| 500 / 503 | "Something went wrong" / "Database unavailable". Never a stack trace. |
| Unassessed transaction | "Not assessed (status PENDING)" instead of a score. |
| Rule not evaluated | Show `assessment_notes` as-is under the assessment. |

## 5. Visual and interaction guidelines ("basic but nice")

- **Structure:** one `base.html` with a header (product name plus nav: Dashboard, Transactions, Alerts, Cases, Customers, Accounts, Merchants), `<main>` and the flash area. Plain Jinja templates, one per page in Section 15's list, plus customers/accounts/merchants.
- **Type and colour:**
  - The system font stack, 16px base and comfortable line height.
  - One neutral palette (near-white background, dark grey text, one restrained accent for links and primary buttons).
  - Semantic badge colours only for status and severity: NORMAL/LOW neutral, MEDIUM amber, HIGH orange-red, CRITICAL red, CLOSED/RESOLVED grey. Text must always say the level; never rely on colour alone.
- **Layout:**
  - Simple data tables with clear headers, right-aligned numeric columns and tabular numbers.
  - Tables scroll horizontally inside their own container on small screens; the page itself never does.
  - Forms are single-column with labels above inputs. Max content width around 1100px.
- **Accessibility:**
  - Real `<label for>`, a visible focus outline, colour contrast ≥ 4.5:1, `<th scope>`, and descriptive link text ("Alert 12", not "click here").
  - Buttons are `<button type="submit">`. Every state-changing action is a POST form (never a GET link).
- **JavaScript:** optional and minimal (`frontend/static/js/main.js`), e.g. a confirm dialog before closing a case. The app must work fully with JS disabled.
- **Avoid:** gradients, animations and transitions, glassmorphism, oversized hero areas, decorative cards, icon-heavy chrome, fake charts, CSS/JS frameworks, emoji, and any metric not returned by a route.

## 6. Acceptance for the future frontend phase

- Every page and action maps to the routes above; there is no new data access.
- The existing `tests/test_integration.py` still passes. Add template-level tests with the Flask test client (status codes, key text present, CSRF field present, empty-state sentence present).
- Manual browser check at 360px and 1280px widths, keyboard-only navigation, JS disabled.
- Only then may visual/browser testing be reported as done.
