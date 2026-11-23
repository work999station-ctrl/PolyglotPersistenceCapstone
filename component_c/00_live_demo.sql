-- ============================================================================
-- Polyglot Persistence Capstone — E-Commerce Marketplace (SoukTech)
-- Component C: 15-Second Live Defense Demo Script
-- ============================================================================
-- Designed for the oral examination & live demo with the professor.
-- Run in psql: \i component_c/00_live_demo.sql
-- ============================================================================

\timing on
\pset pager off

\echo '======================================================================'
\echo '  SOUKTECH CAPSTONE — COMPONENT C LIVE PERFORMANCE DEMO'
\echo '======================================================================'

-- 1. Verify Dataset Size
\echo '\n>>> Step 1: Verifying Realistic Volume (Grading Requirement)...'
SELECT
    'orders' AS table_name, count(*) AS row_count FROM orders
UNION ALL
SELECT
    'order_items', count(*) FROM order_items
UNION ALL
SELECT
    'products', count(*) FROM products
UNION ALL
SELECT
    'customers', count(*) FROM customers;

-- 2. Clean Slate: Drop Tuning Indexes (if already created)
\echo '\n>>> Step 2: Ensuring Clean Baseline (Dropping secondary tuning indexes)...'
DROP INDEX IF EXISTS idx_orders_customer_placed;
DROP INDEX IF EXISTS idx_products_tags_gin;
DROP INDEX IF EXISTS idx_products_seller_id;
DROP INDEX IF EXISTS idx_order_items_product_id;
DROP INDEX IF EXISTS idx_orders_placed_status;
ANALYZE orders;
ANALYZE products;
ANALYZE order_items;

-- 3. Query 1: Unindexed vs Indexed
\echo '\n======================================================================'
\echo '>>> DEMO 1: Query 1 (Customer Order History)'
\echo '>>> BEFORE TUNING: Parallel Sequential Scan over 200,000 orders...'
\echo '======================================================================'
EXPLAIN (ANALYZE, BUFFERS)
SELECT order_id, customer_id, status, placed_at, total_amount
FROM orders
WHERE customer_id = 4287
  AND status IN ('paid', 'shipped', 'delivered')
  AND placed_at >= NOW() - INTERVAL '180 days'
ORDER BY placed_at DESC;

\echo '\n>>> APPLYING COMPOSITE B-TREE: idx_orders_customer_placed...'
CREATE INDEX idx_orders_customer_placed ON orders (customer_id, placed_at DESC);
ANALYZE orders;

\echo '\n>>> AFTER TUNING: Direct B-Tree Index Scan (Zero Sort Node)...'
EXPLAIN (ANALYZE, BUFFERS)
SELECT order_id, customer_id, status, placed_at, total_amount
FROM orders
WHERE customer_id = 4287
  AND status IN ('paid', 'shipped', 'delivered')
  AND placed_at >= NOW() - INTERVAL '180 days'
ORDER BY placed_at DESC;

-- 4. Query 2: Array Containment (GIN Index)
\echo '\n======================================================================'
\echo '>>> DEMO 2: Query 2 (Array Search: tags @> ARRAY["gaming", "laptop"])'
\echo '>>> BEFORE TUNING: Sequential Scan over 25,000 products evaluating @>...'
\echo '======================================================================'
EXPLAIN (ANALYZE, BUFFERS)
SELECT product_id, sku, title, unit_price, stock_qty, tags
FROM products
WHERE is_active = TRUE
  AND tags @> ARRAY['gaming', 'laptop']::TEXT[]
ORDER BY unit_price ASC;

\echo '\n>>> APPLYING INVERTED GIN INDEX: idx_products_tags_gin...'
CREATE INDEX idx_products_tags_gin ON products USING gin (tags);
ANALYZE products;

\echo '\n>>> AFTER TUNING: Bitmap Index Scan on GIN Inverted Posting Lists...'
EXPLAIN (ANALYZE, BUFFERS)
SELECT product_id, sku, title, unit_price, stock_qty, tags
FROM products
WHERE is_active = TRUE
  AND tags @> ARRAY['gaming', 'laptop']::TEXT[]
ORDER BY unit_price ASC;

-- 5. Query 3: Multi-table High-Volume Joins
\echo '\n======================================================================'
\echo '>>> DEMO 3: Query 3 (Seller Revenue: Joining 480k items + 200k orders)'
\echo '>>> BEFORE TUNING: Heavy Hash Joins & Parallel Seq Scans...'
\echo '======================================================================'
EXPLAIN (ANALYZE, BUFFERS)
SELECT
    p.product_id, p.title, c.name AS category_name,
    COUNT(oi.order_item_id) AS total_order_items,
    SUM(oi.quantity) AS units_sold,
    SUM(oi.quantity * oi.unit_price_at_purchase) AS gross_revenue
FROM order_items oi
JOIN orders o ON o.order_id = oi.order_id
JOIN products p ON p.product_id = oi.product_id
JOIN categories c ON c.category_id = p.category_id
WHERE p.seller_id = 42
  AND o.status IN ('paid', 'shipped', 'delivered')
  AND o.placed_at >= NOW() - INTERVAL '120 days'
GROUP BY p.product_id, p.title, c.name
ORDER BY gross_revenue DESC;

\echo '\n>>> APPLYING FOREIGN KEY & RANGE INDEXES...'
CREATE INDEX idx_products_seller_id     ON products (seller_id);
CREATE INDEX idx_order_items_product_id ON order_items (product_id);
CREATE INDEX idx_orders_placed_status   ON orders (placed_at, status);
ANALYZE orders;
ANALYZE order_items;
ANALYZE products;

\echo '\n>>> AFTER TUNING: Index-driven Nested Loop & Bitmap Scans...'
EXPLAIN (ANALYZE, BUFFERS)
SELECT
    p.product_id, p.title, c.name AS category_name,
    COUNT(oi.order_item_id) AS total_order_items,
    SUM(oi.quantity) AS units_sold,
    SUM(oi.quantity * oi.unit_price_at_purchase) AS gross_revenue
FROM order_items oi
JOIN orders o ON o.order_id = oi.order_id
JOIN products p ON p.product_id = oi.product_id
JOIN categories c ON c.category_id = p.category_id
WHERE p.seller_id = 42
  AND o.status IN ('paid', 'shipped', 'delivered')
  AND o.placed_at >= NOW() - INTERVAL '120 days'
GROUP BY p.product_id, p.title, c.name
ORDER BY gross_revenue DESC;

\echo '\n======================================================================'
\echo '  LIVE DEMO COMPLETED SUCCESSFULLY — PROCEED TO TRADE-OFF DISCUSSION'
\echo '======================================================================'
