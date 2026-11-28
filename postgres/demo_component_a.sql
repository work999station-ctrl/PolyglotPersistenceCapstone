-- ============================================================================
-- Polyglot Persistence Capstone — E-Commerce Marketplace (SoukTech)
-- Component A Live Verification & Oral Defense Demo Script
--
-- Usage:
--   docker exec -i advdb-postgres psql -U student -d advdb < postgres/demo_component_a.sql
--
-- Write demonstrations run inside BEGIN ... ROLLBACK so this script is safely
-- repeatable without mutating the reference dataset (SKU-LAP-003 stays at qty 1).
-- ============================================================================

\echo '=== 1. Object-Relational Composite Types & Arrays ==='
SELECT
    seller_id,
    store_name,
    (contact).email            AS seller_email,
    (business_address).city    AS seller_city
FROM sellers
WHERE seller_id <= 5
ORDER BY seller_id;

SELECT product_id, sku, title, stock_qty, tags
FROM products
WHERE tags @> ARRAY['laptop', 'nvme']::TEXT[]
LIMIT 5;

\echo '=== 2. Views & Materialized Views ==='
SELECT product_id, sku, title, category_name, seller_name, unit_price, stock_qty
FROM v_active_catalog
WHERE product_id <= 5
ORDER BY product_id;

SELECT sale_date, category_name, order_count, units_sold, revenue
FROM mv_daily_category_sales
ORDER BY revenue DESC
LIMIT 5;

\echo '=== 3. PL/pgSQL Functions ==='
SELECT
    1 AS order_id,
    fn_calculate_order_total(1)     AS computed_order_1_total,
    fn_customer_lifetime_spend(1)   AS customer_1_lifetime_spend;

\echo '=== 4. Role Least-Privilege Test (app_read) ==='
BEGIN;
SET LOCAL ROLE app_read;
SELECT COUNT(*) AS visible_catalog_products FROM v_active_catalog;
-- Trying to read sensitive customer PII as app_read must fail:
DO $$
BEGIN
    PERFORM * FROM customers LIMIT 1;
    RAISE EXCEPTION 'UNEXPECTED: app_read should NOT have SELECT on customers!';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE 'OK: app_read was correctly blocked from reading customers (permission denied).';
END;
$$;
ROLLBACK;

\echo '=== 5. Row-Level Security (RLS), sp_place_order (FOR UPDATE), Trigger & Inheritance ==='
BEGIN;
SET LOCAL ROLE app_write;
SET LOCAL app.current_customer_id = '1';

-- RLS ensures Customer 1 only sees their own orders (never Customer 2's order_id = 2)
SELECT COUNT(*) AS customer_1_orders,
       COUNT(*) FILTER (WHERE customer_id <> 1) AS leaked_other_customer_orders
FROM orders;

-- Place an order for the last 1 unit of SKU-LAP-003 (product_id = 15)
CALL sp_place_order(1, 15, 1, 'cib', ARRAY['express'], NULL);

-- Verify a second concurrent/subsequent buyer cannot oversell product 15 (stock = 0)
DO $$
DECLARE
    v_oid BIGINT;
BEGIN
    CALL sp_place_order(1, 15, 1, 'cib', ARRAY['express'], v_oid);
    RAISE EXCEPTION 'UNEXPECTED: overselling should have been prevented!';
EXCEPTION
    WHEN SQLSTATE 'P0002' THEN
        RAISE NOTICE 'OK: sp_place_order blocked overselling (SQLSTATE P0002: Insufficient stock).';
END;
$$;

-- Switch to app_admin to inspect the inherited audit_event hierarchy populated by trigger
RESET ROLE;
SET LOCAL ROLE app_admin;
SELECT event_id, actor_role, reason FROM audit_event ORDER BY event_id DESC LIMIT 5;
SELECT event_id, product_id, old_qty, new_qty FROM stock_audit_event ORDER BY event_id DESC LIMIT 5;
ROLLBACK;

\echo '=== Component A Demo Complete (all state cleanly rolled back) ==='

-- ----------------------------------------------------------------------------
-- LIVE 2-TERMINAL CONCURRENCY DEMO INSTRUCTIONS (FOR ORAL DEFENSE):
--   Terminal 1:
--     BEGIN;
--     CALL sp_place_order(1, 15, 1, 'cib', ARRAY['express'], NULL);
--     -- (Keep transaction open! Row product_id=15 is locked via FOR UPDATE.)
--
--   Terminal 2 (run while Terminal 1 is open):
--     BEGIN;
--     CALL sp_place_order(2, 15, 1, 'edahabia', ARRAY['standard'], NULL);
--     -- (Notice Terminal 2 BLOCKS waiting for Terminal 1's lock!)
--
--   Terminal 1:
--     COMMIT;
--     -- Terminal 2 immediately wakes up, sees stock_qty = 0, and raises:
--     -- ERROR: Insufficient stock for product 15 (requested 1, available 0)
--     -- Preventing the Lost Update / overselling anomaly!
-- ----------------------------------------------------------------------------
