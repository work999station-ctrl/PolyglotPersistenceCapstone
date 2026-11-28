# Polyglot Persistence Capstone — Component C: Performance & Tuning Study

**Course**: Advanced Databases (UEF11) · Université Constantine 2 · 2026/2027  
**Domain**: *SoukTech* E-Commerce Marketplace  
**Engine**: PostgreSQL 17 (`advdb-postgres`)  
**Component**: Component C — Performance, Index Tuning & Trade-Off Study

---

## 1. Executive Summary & Objective

Choosing database indexes requires balancing **read acceleration** against **disk storage overhead** and **write amplification**. In Component C, we load a realistic high-volume dataset into our PostgreSQL 17 marketplace schema, capture unindexed baseline execution plans with `EXPLAIN (ANALYZE, BUFFERS, VERBOSE, SETTINGS)` across three representative queries, apply targeted **B-Tree** and **GIN** indexes, re-measure every query, and quantify both disk and `INSERT` latency trade-offs.

All numbers reported below were **measured live** on `postgres:17` via [`component_c/run_benchmark.ps1`](run_benchmark.ps1) against the steady-state checkpointed database (after running `CHECKPOINT;` and `ANALYZE`).

---

## 2. Realistic Data Volume Verification

Per project specifications, miniature datasets (< 10,000 rows) cause PostgreSQL to sequential-scan everything regardless of indexes. Our dataset is generated natively via `generate_series` in [`postgres/initdb/05_seed_volume.sql`](../postgres/initdb/05_seed_volume.sql):

| Table | Role | Verified Row Count | Physical Heap Size | Notes |
| :--- | :--- | ---: | ---: | :--- |
| **`categories`** | Reference / Hierarchy | **100** | 16 kB | 10 root/core categories + 90 subcategories |
| **`sellers`** | Marketplace Vendors | **500** | 120 kB | Composite `contact_info_t` & `address_t` |
| **`customers`** | Registered Buyers | **10,000** | 1,704 kB | Composite `address_t`, loyalty tiers |
| **`products`** | Catalog SKUs | **25,000** | 3,824 kB | Aligned 1-to-1 with MongoDB `catalog_products` |
| **`orders`** | **Main Event Table** | **800,000** | **137 MB** | 2 years of orders, composite `shipping_address`, `flags TEXT[]` |
| **`order_items`** | Normalized Line Items | **1,439,999** | **83 MB** | 1–3 distinct products per order |
| **`payments`** | Transaction Ledger | **800,000** | 59 MB | 1-to-1 payment records |

---

## 3. The Three Representative Queries (Live `EXPLAIN (ANALYZE, BUFFERS)`)

### Query 1: Customer Order History with Status & Date Filtering (Composite B-Tree)

* **Business Scenario**: Customer `#4287` loads their "My Orders" portal showing completed/active orders from the past 180 days, sorted newest first.
* **SQL**:
  ```sql
  SELECT order_id, customer_id, status, placed_at, total_amount
  FROM orders
  WHERE customer_id = 4287
    AND status IN ('paid', 'shipped', 'delivered')
    AND placed_at >= NOW() - INTERVAL '180 days'
  ORDER BY placed_at DESC;
  ```
* **Before Tuning (Unindexed)**:
  * **Plan**: `Gather Merge` → `Sort` → `Parallel Seq Scan on orders` (2 parallel workers)
  * **Buffers**: `shared hit=395, read=17,220` (**17,615 total blocks**, scanning the entire 137 MB table to return 13 rows)
  * **Execution Time**: **24.553 ms** (total worker scan time ~60 ms across 3 processes)
* **Index Applied**:
  ```sql
  CREATE INDEX IF NOT EXISTS idx_orders_customer_placed
      ON orders (customer_id, placed_at DESC);
  ```
* **After Tuning**:
  * **Plan**: `Sort (25 kB)` → `Bitmap Heap Scan on orders (exact=19 blocks)` → `Bitmap Index Scan on idx_orders_customer_placed`
  * **Why Bitmap Heap Scan?** The 19 matching rows for customer `#4287` are spread across 19 different heap pages; PostgreSQL scans 3 index pages to collect their TIDs and fetches those 19 heap blocks in physical order before sorting 13 surviving rows in memory (`25 kB`).
  * **Buffers**: `shared hit=4, read=21` (**25 total blocks** — **99.86% reduction**)
  * **Execution Time**: **0.217 ms** (**113× faster**)

---

### Query 2: High-Priority Insured Dispatch Filter (Mandatory GIN Index on `orders.flags`)

* **Business Scenario**: Fulfillment operations queries the 800,000-row `orders` table for orders carrying **both** `'priority'` AND `'vip_insured'` flags (0.2% selectivity — 1,600 rows total, 456 in `'paid'`/`'shipped'` status), returning the 50 newest orders.
* **SQL**:
  ```sql
  SELECT order_id, customer_id, status, total_amount, flags, placed_at
  FROM orders
  WHERE flags @> ARRAY['priority', 'vip_insured']::TEXT[]
    AND status IN ('paid', 'shipped')
  ORDER BY placed_at DESC
  LIMIT 50;
  ```
* **Before Tuning (Unindexed)**:
  * **Plan**: `Limit` → `Sort (top-N heapsort)` → `Gather` → `Parallel Seq Scan on orders` (2 parallel workers)
  * **Buffers**: `shared hit=697, read=17,124` (**17,821 total blocks**)
  * **Execution Time**: **41.051 ms** (total worker scan time ~110 ms across 3 processes)
* **Index Applied**:
  ```sql
  CREATE INDEX IF NOT EXISTS idx_orders_flags_gin
      ON orders USING gin (flags);
  ```
* **Why GIN instead of B-Tree?** A B-Tree indexes whole array values as scalar keys and cannot evaluate array containment (`@>`). A **GIN (Generalized Inverted Index)** decomposes each array into distinct elements (`'priority'`, `'vip_insured'`, etc.), maps each element to a posting list of row TIDs, and intersects those posting lists in memory (**5 index buffers in 0.518 ms**).
* **After Tuning**:
  * **Plan**: `Limit` → `Sort (top-N heapsort)` → `Bitmap Heap Scan on orders (exact=1,600 blocks)` → `Bitmap Index Scan on idx_orders_flags_gin`
  * **Buffers**: `shared hit=1,184, read=421` (**1,605 total blocks** — **91.0% reduction**)
  * **Execution Time**: **7.607 ms** (**5.4× faster**, single-threaded)

---

### Query 3: Seller Quarterly Revenue Aggregation (Foreign Key B-Tree Joins)

* **Business Scenario**: Merchant analytics dashboard for Vendor `#42`, aggregating order count, units sold, and gross revenue per product across the past 120 days (joining `order_items`, `orders`, `products`, and `categories`).
* **SQL**:
  ```sql
  SELECT p.product_id, p.title, c.name AS category_name,
         COUNT(oi.order_item_id) AS total_order_items,
         SUM(oi.quantity) AS units_sold,
         SUM(oi.quantity * oi.unit_price_at_purchase) AS gross_revenue
  FROM order_items oi
  JOIN orders o      ON o.order_id    = oi.order_id
  JOIN products p    ON p.product_id  = oi.product_id
  JOIN categories c  ON c.category_id = p.category_id
  WHERE p.seller_id = 42
    AND o.status IN ('paid', 'shipped', 'delivered')
    AND o.placed_at >= NOW() - INTERVAL '120 days'
  GROUP BY p.product_id, p.title, c.name
  ORDER BY gross_revenue DESC;
  ```
* **Before Tuning (Unindexed)**:
  * **Plan**: `Finalize GroupAggregate` → `Gather Merge` → `Hash Join` (`Parallel Seq Scan on order_items` [1.44M rows] + `Seq Scan on products` [25k rows]) → `Nested Loop` (`Index Scan using orders_pkey`)
  * **Buffers**: `shared hit=6,497, read=11,989` (**18,486 total blocks**)
  * **Execution Time**: **67.906 ms** (total worker CPU time ~185 ms across 3 processes)
* **Indexes Applied**:
  ```sql
  CREATE INDEX IF NOT EXISTS idx_products_seller_id     ON products (seller_id);
  CREATE INDEX IF NOT EXISTS idx_order_items_product_id ON order_items (product_id);
  ```
  *(Note: PostgreSQL does not auto-index foreign key columns. Notice we intentionally did **not** add an extra `orders(placed_at, status)` index because the planner joins `orders` via `orders_pkey (order_id)` — avoiding unused index overhead.)*
* **After Tuning**:
  * **Plan**: `GroupAggregate` → `Nested Loop` using `Bitmap Index Scan on idx_products_seller_id` (50 products, 2 buffers) → `Bitmap Index Scan on idx_order_items_product_id` (1,600 items, 150 index buffers) → `Index Scan using orders_pkey`
  * **Buffers**: `shared hit=6,559, read=1,654` (**8,213 total blocks** — **55.6% fewer total buffers** and **86.2% fewer physical disk reads**)
  * **Execution Time**: **19.332 ms** (**3.5× faster**, zero parallel worker overhead)

---

## 4. Before / After Comparison Summary

| Query | Workload | Before Plan | After Plan | Before Buffers | After Buffers | Before Time | After Time | Speedup |
| :---: | :--- | :--- | :--- | :---: | :---: | :---: | :---: | :---: |
| **Q1** | Customer Order History | Parallel Seq Scan + Sort | Bitmap Index Scan (`idx_orders_customer_placed`) | 17,615 | **25** (-99.9%) | 24.553 ms | **0.217 ms** | **113×** |
| **Q2** | Flag Containment (`@>`) | Parallel Seq Scan + Top-N Sort | Bitmap Index Scan (`idx_orders_flags_gin`) | 17,821 | **1,605** (-91.0%) | 41.051 ms | **7.607 ms** | **5.4×** |
| **Q3** | Seller 4-Table Aggregation | Parallel Seq Scan (`order_items`, `products`) | Bitmap Index Scans (`seller_id`, `product_id`) + Nested Loop | 18,486 | **8,213** (-55.6%) | 67.906 ms | **19.332 ms** | **3.5×** |

*(Note on parallel execution: On PostgreSQL 17 with `max_parallel_workers_per_gather = 2` and SSD storage, parallel workers cut wall-clock sequential scan times roughly 2.5× compared to single-worker execution; even against parallel baselines, our indexes eliminate 55%–99.9% of shared buffer I/O and run entirely single-threaded.)*

---

## 5. Quantitative Trade-Off Analysis (`04_tradeoff_benchmarks.sql`)

### Trade-Off 1: Disk Storage Overhead
Measured directly via `pg_relation_size()` and `pg_indexes_size()`:

| Table | Row Count | Heap Size | Total Index Size | Total Size | Index Overhead % |
| :--- | ---: | ---: | ---: | ---: | ---: |
| **`orders`** | 800,000 | 137 MB | 43 MB | 180 MB | **+31.06%** |
| **`order_items`** | 1,439,999 | 83 MB | 89 MB | 172 MB | **+107.31%** |
| **`products`** | 25,000 | 3,824 kB | 1,544 kB | 5,408 kB | **+40.38%** |
| **`customers`** | 10,000 | 1,704 kB | 1,080 kB | 2,824 kB | **+63.38%** |
| **`sellers`** | 500 | 120 kB | 88 kB | 240 kB | **+73.33%** |

Individual Component C index footprints:
- `idx_orders_customer_placed` (composite B-Tree on 800k rows): **24 MB**
- `idx_order_items_product_id` (B-Tree on 1.44M rows): **10,056 kB** (~9.8 MB)
- `idx_orders_flags_gin` (GIN on 800k array rows): **1,328 kB** (very compact because the tag vocabulary has low cardinality, storing compressed posting trees)
- `idx_products_seller_id` (B-Tree on 25k rows): **192 kB**
- Notice that on **`order_items`**, the combined index footprint (**89 MB**) actually **exceeds the table heap (83 MB)** due to `order_items_pkey` (31 MB), `uq_order_product` (48 MB), and `idx_order_items_product_id` (9.8 MB).

### Trade-Off 2: Write Amplification (`INSERT` Latency Penalty)
Measured by inserting **50,000 orders** into two identical tables (`bench_orders_unindexed` with PK only vs. `bench_orders_indexed` with PK + Composite B-Tree + GIN on `flags`):

| Benchmark | Rows Inserted | Measured Time | Throughput |
| :--- | ---: | ---: | ---: |
| **Unindexed** (`PK` only) | 50,000 | **376.334 ms** | ~132,861 rows/sec |
| **Indexed** (`PK` + Composite B-Tree + GIN) | 50,000 | **744.375 ms** | ~67,170 rows/sec |
| **Write Amplification Impact** | — | **+368.0 ms (+97.8%)** | **~1.98× slower writes** |

Every `INSERT` must update the heap tuple plus both B-Tree structures and the GIN pending list (`fastupdate`), doubling write latency. This is why we audited our query plans and **dropped unused secondary indexes** (such as `orders(placed_at, status)`).

---

## 6. Note on Optional Citus Bonus

The optional Citus distribution bonus (`docker compose --profile citus up -d`) was **not executed** because the provided standard course [`docker-compose.yml`](../docker-compose.yml) includes only `postgres:17`, `mongo:8`, `neo4j:5`, and `cassandra:5` (without a `citus` profile or Citus extension), and Ground Rule 2 strictly prohibits changing engine versions or adding services outside the course lab.
