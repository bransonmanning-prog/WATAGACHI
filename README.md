# WATAGACHI ERP

A static, editable ERP preview for WATAGACHI smart hydration products. The site keeps the current ERP pages and sample dataset, adds Supabase Auth for employee logins, and syncs the editable ERP snapshot to Supabase for signed-in employees.

## Run locally

Serve the folder with a static web server and open `index.html`. Sign in or create an account using Supabase Auth. The publishable project URL/key are in `supabase-config.js`; publishable keys are intended for browser use, while Supabase row-level security protects the data. Never put a service-role or secret key in this repository.

## Supabase setup

1. In Supabase SQL Editor, run `supabase/schema.sql`. This creates the tables, makes every account an employee, allows all authenticated accounts to read/write the shared `erp_state`, and enables realtime updates. The matching migration is in `supabase/migrations/20261119000000_watagachi_initial_schema.sql` for version control.
2. In Supabase Authentication settings, turn off **Confirm email** and make sure MFA is not required. Set the allowed site URL to the deployed site.
3. Create an employee account on the sign-in page using an email and password. With confirmation off, sign-in should proceed without an email step.
4. If `erp_state` is empty, the first signed-in employee seeds it from that browser's current sample data. Later edits sync to the shared `erp_state` record.

5. To enable customer self-service pickup confirmation, run `supabase/customer_pickup_confirmation.sql` once in Supabase SQL Editor after the base schema is installed. Customers see a disabled **Pick up** button until staff mark an order fulfilled; pickup confirmation retains the closed order and records its pickup timestamp.
6. To enable customer returns within 30 days of pickup, run `supabase/customer_returns_30_day.sql` after the base schema. It is additive: it adds a pickup timestamp column and a private return-request table/functions without changing existing business records. Customers can request returns for picked-up items; staff receive and inspect the goods, then process the return in the ERP to record a contra-revenue credit and inventory disposition. The app does not issue cash refunds through a payment processor. Older closed pickup rows without a pickup timestamp are not automatically considered eligible because their actual pickup date is unknown.
7. To limit customer pickup requests to the next 90 days, run `supabase/customer_pickup_90_day_window.sql` after the base schema. The customer page disables dates outside that window and shows “—” for availability; the database RPC also rejects out-of-window dates. In-window catalog quantities are current available stock after existing commitments, rechecked when the customer submits the order. This update does not change existing orders or inventory.

The app uses one JSON snapshot for the working preview; it does not yet write directly to each normalized table. For a production system, migrate updates to validated transactions or RPCs and review each RLS policy.

## Nov. 30 PO demo cleanup

After saving a separate Supabase backup, run `supabase/cancel_nov30_open_pos.sql` in the SQL Editor if you want to remove open purchase orders dated `2026-11-30` from active MRP coverage. The script first stores the full `erp_state` payload in `public.erp_state_backups`, then marks those open POs `Cancelled` while retaining their rows and any quantities already received. Refresh the ERP after running it. It does not alter sales, demand, inventory, or received financial history.

## GitHub and Supabase

Keep this source (including `supabase/migrations`) in your GitHub repository. Supabase's GitHub integration can track and deploy schema migrations from that repository; it does not put the live business records in GitHub. Records stay in Supabase, and schema changes are represented as migration files.

## Size-specific bottle bodies and POS order history

The ERP now uses a separate stainless-steel body component in each bottle BOM. Standard unit costs are: Gulp Goblin 40 oz $8.40, Chug Bug 32 oz $7.70, Sip Happens 24 oz $7.00, and Sipsqueak 14 oz $6.20. Summit Metalworks remains the typical supplier. Existing body-component inventory, PO lines, stock-history entries, and bottle COGS are converted by a versioned in-app migration on the first employee sign-in after deployment. It keeps PO references, suppliers, dates, statuses, quantities, and transaction dates; old generic quantities are allocated by historical sales mix. Download a shared-data backup before deploying, then let one employee open the site and wait for the shared-data save to finish before the team continues editing. No Supabase schema migration is required for this payload update.

Completed POS receipts are also saved as fulfilled records in Sales Orders, linked to their transaction rows and excluded from open MRP demand. Return credits appear as contra-revenue in the P&L; the ledger does not confirm or send an actual cash refund. A manager must settle that payment separately. `supabase/verify_six_month_history.sql` is a read-only check for recent sales coverage and remaining generic body PO lines.

Customer return requests reserve the ordered returnable quantity to prevent duplicate/over-quantity requests. A request remains pending until staff records the return in the Returns & Exchanges ledger; accepted merchandise is added back to finished goods inventory at the current rolled-up product cost, while scrap follows the existing loss workflow.

## Production orders

Creating a work order records a **Draft** with a planned date and does not move stock. **Issue components** checks the selected location against the parent's BOM and consumes the components, then records the actual start time. **Complete** records whole-unit good, scrap, and rework quantities plus a reason for quality losses; good units are received into finished-goods inventory at the rolled-up BOM cost, scrap is recorded as an expense, and the finished order feeds the production yield, scrap, and cycle-time report. Drafts are shown by planned start date; issued and completed orders are shown by their actual start/finish dates.

## Sample data

The employee ERP uses 14 active parent/product variants (including three colors for each of the four bottle families) and 18 active child components, for 32 active item barcodes. The four uncolored bottle records remain as inactive templates. Each color-specific bottle has its matching steel-body component in its BOM. The customer pickup catalog offers the same active color variants.

## Product colors and retail customer directory

On the first employee sign-in after deploying the color update, the ERP creates the 12 bottle-color parent variants and their 12 matching color-specific steel bottle-body components. It keeps a `colorVariantMigrationBackup` inside the shared ERP state, along with migration version and audit information. Existing inventory, sales, orders, BOM demand, PO quantities, returns, production records, and financial totals are remapped while preserving their quantities and value. When old transactions or orders did not store a color, the ERP labels the weighted color assignment as an estimate; it does not claim to know the original choice.

Color choices flow through employee POS, sales orders, inventory and barcode labels, purchase-order parts, work orders, MRP, BOM explosion, manager color-sales reporting, and the customer pickup catalog. The Customers page adds Park City Supply Co., Aspen Adventure Shop, Sage Outdoor Club, Northside Wellness, River Market, and Little Sprouts, with sales-based priority, typical products, and expandable open orders. It shows remaining named customers in a separate section. Sales orders allow selecting those stores or entering an individual/custom customer name.

Supplier quote guidance for the color-specific bottle-body parts points to Summit Metalworks. The other color popularity splits are illustrative weighted demo estimates, not verified WATAGACHI sales research. Store-account profiles are demo accounts; no customer or supplier identities are inferred from external data.

After the ERP has saved `colorVariantMigrationVersion` to the shared `erp_state` record, run `supabase/colorize_legacy_pickup_orders.sql` once in Supabase SQL Editor. It remaps any older colorless customer pickup order lines to a weighted color variant, preserving quantities, prices, order statuses, and dates. It also stores the old product ID and estimate note on each remapped line for audit. The script is one SQL query and does not change the schema. Its results show how many pickup orders were updated and how many variants were available. It can be rerun safely; already mapped lines are left alone.
