# WATAGACHI ERP

A static, editable ERP preview for WATAGACHI smart hydration products. The site keeps the current ERP pages and sample dataset, adds Supabase Auth for employee logins, and syncs the editable ERP snapshot to Supabase for signed-in employees.

## Run locally

Serve the folder with a static web server and open `index.html`. Sign in or create an account using Supabase Auth. The publishable project URL/key are in `supabase-config.js`; publishable keys are intended for browser use, while Supabase row-level security protects the data. Never put a service-role or secret key in this repository.

## Supabase setup

1. In Supabase SQL Editor, run `supabase/schema.sql`. This creates the tables, makes every account an employee, allows all authenticated accounts to read/write the shared `erp_state`, and enables realtime updates. The matching migration is in `supabase/migrations/20261119000000_watagachi_initial_schema.sql` for version control.
2. In Supabase Authentication settings, turn off **Confirm email** and make sure MFA is not required. Set the allowed site URL to the deployed site.
3. Create an employee account on the sign-in page using an email and password. With confirmation off, sign-in should proceed without an email step.
4. If `erp_state` is empty, the first signed-in employee seeds it from that browser's current sample data. Later edits sync to the shared `erp_state` record.

5. To enable customer self-service pickup confirmation, run `supabase/customer_pickup_confirmation.sql` once in Supabase SQL Editor after the base schema is installed. It adds a permission-checked function only; it does not alter existing order rows, inventory, or financial records. Customers see a disabled **Pick up** button until staff mark an order fulfilled. The customer can then confirm pickup; the record stays in Supabase as `closed` and is removed from the active customer order list. Employee Sales Orders and Pickup Orders show **Picked up** after realtime refresh.

The app uses one JSON snapshot for the working preview; it does not yet write directly to each normalized table. For a production system, migrate updates to validated transactions or RPCs and review each RLS policy.

## Nov. 30 PO demo cleanup

After saving a separate Supabase backup, run `supabase/cancel_nov30_open_pos.sql` in the SQL Editor if you want to remove open purchase orders dated `2026-11-30` from active MRP coverage. The script first stores the full `erp_state` payload in `public.erp_state_backups`, then marks those open POs `Cancelled` while retaining their rows and any quantities already received. Refresh the ERP after running it. It does not alter sales, demand, inventory, or received financial history.

## GitHub and Supabase

Keep this source (including `supabase/migrations`) in your GitHub repository. Supabase's GitHub integration can track and deploy schema migrations from that repository; it does not put the live business records in GitHub. Records stay in Supabase, and schema changes are represented as migration files.

## Sample data

The browser sample includes six parent products, components and barcodes, BOMs, customer demand, inventory, suppliers, purchase orders, returns, production history, and financial transactions. Employee accounts can enter customer details on the pickup-order page; customers do not sign in to the ERP. The sample records are planning/demo information, not vendor quotes or production specifications.
