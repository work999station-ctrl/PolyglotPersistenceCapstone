# Presentation Slides: Component C — Performance & Index Tuning Study

**Course**: Advanced Databases (UEF11) · Final Capstone Project · Université Constantine 2  
**Team**: Zaki & Seif  
**Domain**: *SoukTech* E-Commerce Marketplace  
**Engine**: PostgreSQL 17

---

## Slide 1: Component C — Mission & Scope

### Tuning the Object-Relational Backbone
* **Objective**: Measure, accelerate, and defend indexing strategies for our PostgreSQL 17 transactional core.
* **Core Philosophy**:
  * Every index is a deliberate trade-off between **read acceleration**, **write throughput**, and **disk storage**.
  * Performance tuning is meaningless on miniature tables (< 10,000 rows) where PostgreSQL defaults to sequential scans.
* **Component C Workflow**:
  1. Generate realistic volume natively via set-based `generate_series`.
  2. Capture unindexed baseline plans with `EXPLAIN (ANALYZE, BUFFERS)`.
  3. Apply targeted **B-Tree** and **Inverted GIN** indexes.
  4. Re-measure plans and quantify storage + write amplification trade-offs.

---

## Slide 2: Realistic Sizing Strategy

### Scale of the *SoukTech* PostgreSQL Core
* **800,000 `orders`** (`137 MB` heap — Main Event Table, 2 years of history)
* **1,439,999 `order_items`** (`83 MB` heap — 1 to 3 items per order)
* **800,000 `payments`** (`59 MB` heap)
* **25,000 `products`** (`3.8 MB`, aligned 1-to-1 with MongoDB `catalog_products`)
* **10,000 `customers`**, **500 `sellers`**, **100 `categories`**
* Generated natively in `postgres/initdb/05_seed_volume.sql` on fresh Docker startup.

---

## Slide 3: Query 1 — Customer Order History (Composite B-Tree)

### Workload: Customer `#4287` "My Orders" (last 180 days, newest first)
```sql
SELECT order_id, customer_id, status, placed_at, total_amount
FROM orders
WHERE customer_id = 4287
  AND status IN ('paid', 'shipped', 'delivered')
  AND placed_at >= NOW() - INTERVAL '180 days'
ORDER BY placed_at DESC;
```
### Optimization:
```sql
CREATE INDEX idx_orders_customer_placed ON orders (customer_id, placed_at DESC);
```
* **Why `(customer_id, placed_at DESC)`?** Equality (`=`) column first narrows 800k rows to ~80; range (`>=`) column second slices directly to 19 recent rows.
* **Measured Transformation:**
  * **Before:** `Parallel Seq Scan` across 800k rows → **17,615 buffers**, **24.553 ms**.
  * **After:** `Bitmap Index Scan` + `Bitmap Heap Scan` → **25 buffers (-99.9%)**, **0.217 ms (113× faster)**.

---

## Slide 4: Query 2 — Priority Insured Dispatch (Mandatory GIN Index)

### Workload: Rare array flag filter (`0.2%` of 800,000 orders)
```sql
SELECT order_id, customer_id, status, total_amount, flags, placed_at
FROM orders
WHERE flags @> ARRAY['priority', 'vip_insured']::TEXT[]
  AND status IN ('paid', 'shipped')
ORDER BY placed_at DESC LIMIT 50;
```
### Optimization:
```sql
CREATE INDEX idx_orders_flags_gin ON orders USING gin (flags);
```
* **Why GIN instead of B-Tree?** B-Tree cannot search *inside* array elements. GIN splits arrays into individual elements (`'priority'`, `'vip_insured'`) with posting lists of row IDs and intersects them in memory (**5 index buffers in 0.518 ms**).
* **Measured Transformation:**
  * **Before:** `Parallel Seq Scan` across 800k rows → **17,821 buffers**, **41.051 ms**.
  * **After:** `Bitmap Index Scan on idx_orders_flags_gin` → **1,605 buffers (-91.0%)**, **7.607 ms (5.4× faster)**.

---

## Slide 5: Query 3 — Seller Quarterly Revenue (Foreign Key B-Trees)

### Workload: Vendor `#42` 4-table aggregation over 1.44M `order_items`
```sql
SELECT p.product_id, p.title, c.name, COUNT(oi.order_item_id),
       SUM(oi.quantity), SUM(oi.quantity * oi.unit_price_at_purchase)
FROM order_items oi
JOIN orders o     ON o.order_id = oi.order_id
JOIN products p   ON p.product_id = oi.product_id
JOIN categories c ON c.category_id = p.category_id
WHERE p.seller_id = 42 AND o.status IN ('paid', 'shipped', 'delivered')
  AND o.placed_at >= NOW() - INTERVAL '120 days'
GROUP BY p.product_id, p.title, c.name ORDER BY gross_revenue DESC;
```
### Optimization (PostgreSQL does NOT auto-index Foreign Keys!):
```sql
CREATE INDEX idx_products_seller_id     ON products (seller_id);
CREATE INDEX idx_order_items_product_id ON order_items (product_id);
```
* **Measured Transformation:**
  * **Before:** `Parallel Seq Scan` on 1.44M `order_items` + 25k `products` → **18,486 buffers**, **67.906 ms**.
  * **After:** `Bitmap Index Scans` + `Nested Loop` + `orders_pkey` → **8,213 buffers (-55.6% total, -86.2% disk reads)**, **19.332 ms (3.5× faster)**.

---

## Slide 6: Measured Before / After Benchmark Matrix

| Query | Workload | Before Buffers | After Buffers | Before Time | After Time | Speedup |
| :---: | :--- | :---: | :---: | :---: | :---: | :---: |
| **Q1** | Customer Orders (Composite B-Tree) | 17,615 | **25** (-99.9%) | 24.553 ms | **0.217 ms** | **113×** |
| **Q2** | Flag Containment (`orders.flags` GIN) | 17,821 | **1,605** (-91.0%) | 41.051 ms | **7.607 ms** | **5.4×** |
| **Q3** | Seller 4-Table Aggregation (FK B-Trees) | 18,486 | **8,213** (-55.6%) | 67.906 ms | **19.332 ms** | **3.5×** |

---

## Slide 7: Measured Index Trade-Offs (`04_tradeoff_benchmarks.sql`)

### 1. Write Amplification Penalty (50,000 `orders` Inserted)
* **Unindexed (`PK` only):** `376.334 ms` (~132,861 rows/sec)
* **Indexed (`PK` + Composite B-Tree + GIN):** `744.375 ms` (~67,170 rows/sec)
* **Measured Penalty:** **+97.8% latency (~1.98× slower writes)** — every `INSERT` updates both B-Trees and the GIN pending list.

### 2. Disk Storage Overhead (`pg_relation_size` vs `pg_indexes_size`)
* **`orders` (800k rows):** `137 MB` heap + `43 MB` indexes (**+31.1%**) — `idx_orders_flags_gin` is only `1,328 kB`!
* **`order_items` (1.44M rows):** `83 MB` heap + `89 MB` indexes (**+107.3%** — indexes are larger than the table heap itself!).

---

## Slide 8: Oral Defense Q&A Cheat Sheet

* **Q: Why did Q1 use `Bitmap Index Scan` + `Sort` instead of a direct `Index Scan`?**
  * *A:* Customer `#4287`'s 19 orders sit on 19 scattered 8 KB pages. Collecting those 19 page IDs via `Bitmap Index Scan` and reading them in physical disk order (`Bitmap Heap Scan`) followed by a tiny 25 kB in-RAM sort is cheaper than random disk jumps.
* **Q: Why didn't you add an index on `orders(placed_at, status)` for Q3?**
  * *A:* `EXPLAIN ANALYZE` proved Q3 joins `orders` via `orders_pkey (order_id)` after filtering by `seller_id` and `product_id`. Avoiding unused indexes saves disk space and write throughput.
* **Q: Why wasn't the optional Citus bonus executed?**
  * *A:* The provided course `docker-compose.yml` omits the Citus profile/extension, and Ground Rule 2 forbids altering the standard lab engines.
