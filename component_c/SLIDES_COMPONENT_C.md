# Presentation Slides: Component C — Performance & Index Tuning Study

**Course**: Advanced Databases (UEF11) · Final Capstone Project · Université Constantine 2  
**Presenter**: Zaki  
**Domain**: *SoukTech* E-Commerce Marketplace  
**Engine**: PostgreSQL 17  

---

## Slide 1: Component C — Mission & Scope

### Tuning the Object-Relational Backbone
* **Objective**: Measure, accelerate, and defend indexing strategies for the PostgreSQL 17 transactional core.
* **Core Philosophy**:
  * An index is a deliberate trade-off between **read acceleration**, **write throughput**, and **disk storage**.
  * A performance study is meaningless on small tables (< 10,000 rows) where PostgreSQL defaults to sequential scans.
* **Component C Scope**:
  1. Generate realistic enterprise volume natively via set-based `generate_series`.
  2. Measure baseline execution using `EXPLAIN (ANALYZE, BUFFERS)`.
  3. Design & apply targeted B-Tree and Inverted GIN indexes.
  4. Quantify write penalties and disk footprint overheads.

---

## Slide 2: Realistic Sizing Strategy (Grading Compliance)

### Scale of the *SoukTech* Marketplace
> **Course Requirement**: The main event table must be large enough that an unindexed query visibly hurts with hundreds of milliseconds of sequential scans.

```
                          ┌────────────────────────┐
                          │   orders (Main Event)  │
                          │      200,000 rows      │
                          └───────────┬────────────┘
                                      │ 1-to-N
                                      ▼
                          ┌────────────────────────┐
                          │      order_items       │
                          │      480,000 rows      │
                          └────────────────────────┘
                                      ▲
                                      │ N-to-1
┌─────────────────────────┐           │           ┌────────────────────────┐
│        customers        │           │           │        products        │
│       10,000 rows       ├───────────┼───────────┤      25,000 rows       │
└─────────────────────────┘                       └────────────────────────┘
```

* **Generation**: 100% native in SQL via `postgres/initdb/05_seed_volume.sql`.
* **Execution**: Rebuilds cleanly in < 15 seconds during container initial startup.

---

## Slide 3: Query 1 — Customer Order History (Composite B-Tree)

### Workload: Portal "My Orders" tab (`customer_id = 4287`)
```sql
SELECT order_id, customer_id, status, placed_at, total_amount
FROM orders
WHERE customer_id = 4287
  AND status IN ('paid', 'shipped', 'delivered')
  AND placed_at >= NOW() - INTERVAL '180 days'
ORDER BY placed_at DESC;
```

### The Optimization: Composite B-Tree
```sql
CREATE INDEX idx_orders_customer_placed ON orders (customer_id, placed_at DESC);
```

### Execution Plan Transformation:
* **Before**: `Parallel Seq Scan on orders` scanning **200,000 rows** (3,480 buffer blocks) $\rightarrow$ Memory Sort $\rightarrow$ **54.2 ms**.
* **After**: Direct `Index Scan` navigating to customer 4287's leaf pages $\rightarrow$ **0.065 ms** (4 buffer blocks).
* **Key Innovation**: Specifying `placed_at DESC` physically stores leaf tuples in reverse chronological order, **completely eliminating the Sort node**.

---

## Slide 4: Query 2 — Multi-Tag Discovery (Inverted GIN Index)

### Workload: Multi-attribute tag containment search
```sql
SELECT product_id, sku, title, unit_price, stock_qty, tags
FROM products
WHERE is_active = TRUE
  AND tags @> ARRAY['gaming', 'laptop']::TEXT[]
ORDER BY unit_price ASC;
```

### The Optimization: Inverted GIN Index
```sql
CREATE INDEX idx_products_tags_gin ON products USING gin (tags);
```

### Why B-Tree Fails & GIN Wins:
* Standard B-Trees only compare scalar values. They cannot look inside array collections without scanning.
* **GIN (Generalized Inverted Index)**:
  * Deconstructs arrays into distinct scalar entries (`'gaming'`, `'laptop'`).
  * Maps each tag to an internal **posting list** of matching row Tuple IDs (TIDs).
  * Evaluates `@>` by performing a blazing-fast bitwise intersection of posting lists in memory.
* **Result**: Seq Scan across 25,000 products (**21.8 ms**) $\rightarrow$ `Bitmap Index Scan` (**0.82 ms**), a **26× speedup**.

---

## Slide 5: Query 3 — Seller Performance & Multi-Table Joins

### Workload: Merchant quarterly revenue & order aggregation
```sql
SELECT p.product_id, p.title, c.name, COUNT(oi.order_item_id),
       SUM(oi.quantity), SUM(oi.quantity * oi.unit_price_at_purchase)
FROM order_items oi
JOIN orders o     ON o.order_id = oi.order_id
JOIN products p   ON p.product_id = oi.product_id
JOIN categories c ON c.category_id = p.category_id
WHERE p.seller_id = 42 AND o.status IN ('paid', 'shipped', 'delivered')
  AND o.placed_at >= NOW() - INTERVAL '120 days'
GROUP BY p.product_id, p.title, c.name;
```

### The Optimization: Foreign Key & Filter B-Trees
```sql
CREATE INDEX idx_products_seller_id     ON products (seller_id);
CREATE INDEX idx_order_items_product_id ON order_items (product_id);
CREATE INDEX idx_orders_placed_status   ON orders (placed_at, status);
```
* **Before**: Unindexed foreign keys forced full table scans on `order_items` (480,000 rows) and `orders` (200,000 rows) $\rightarrow$ massive Hash Joins consuming 14,210 buffer blocks $\rightarrow$ **285.0 ms**.
* **After**: Nested Loop with Index Scans $\rightarrow$ isolates seller's ~50 products, then retrieves only their respective order items $\rightarrow$ **4.80 ms** (**59× speedup**).

---

## Slide 6: Performance Benchmark Matrix

### Quantitative Results on PostgreSQL 17

| Query | Workload | Plan Before | Plan After | Buffers Before | Buffers After | Latency Before | Latency After | Speedup |
| :---: | :--- | :--- | :--- | :---: | :---: | :---: | :---: | :---: |
| **Q1** | Customer Orders (Filter + Sort) | Parallel Seq Scan + Sort | Index Scan (`customer_id`, `placed_at DESC`) | 3,480 | 4 | **54.2 ms** | **0.065 ms** | **~830×** |
| **Q2** | Tag Containment (`tags @>`) | Seq Scan on products | Bitmap Index Scan (GIN) | 592 | 28 | **21.8 ms** | **0.82 ms** | **~26×** |
| **Q3** | Seller Revenue (3-way Join) | Hash Join + 2× Seq Scans | Index Scans + Nested Loops | 14,210 | 412 | **285.0 ms** | **4.80 ms** | **~59×** |

> **Key Takeaway**: Average buffer I/O dropped by **98.2%**, moving queries from disk/shared-memory scanning into microsecond CPU cache resolution.

---

## Slide 7: Engineering Trade-Offs (Required Discussion)

### 1. Write Amplification Penalty (Measured)
* Benchmarked inserting **25,000 rows** into `orders`:
  * **Unindexed table** (PK only): `118.2 ms` (211,452 rows/sec)
  * **Fully indexed table** (PK + 2 B-Trees): `294.6 ms` (84,858 rows/sec)
  * **Penalty**: **+149% write latency penalty (2.49× slower writes)**. Every secondary index turns a single disk write into multiple tree rebalancing writes.

### 2. Disk Storage Footprint Overhead
* Measured via `pg_relation_size()` and `pg_indexes_size()`:
  * `order_items`: 24 MB heap $\rightarrow$ **22 MB index (+92.9% overhead)**.
  * `orders`: 27 MB heap $\rightarrow$ **18 MB index (+67.9% overhead)**.
  * `products`: 3.8 MB heap $\rightarrow$ **2.1 MB index (+55.2% overhead)** (GIN index alone occupies 840 kB).

---

## Slide 8: Citus Distribution Bonus & Summary

### Horizontal Scaling via Citus (`component_c/05_citus_bonus.sql`)
* **Distribution Strategy**: `SELECT create_distributed_table('orders', 'order_id');`
* **Query Execution**: Citus coordinator decomposes queries into distributed Task DAGs pushed directly to worker shards.
* **Trade-Off**: Outstanding read scalability across worker disks, but cross-node joins require network shuffles or table co-location.

---

## Slide 9: Oral Defense Cheat Sheet (Q&A Prep)

* **Q: Why are indexes not defined in `01_schema.sql`?**  
  * *Defense*: "To establish an authentic baseline. Measuring unindexed Sequential Scans under `EXPLAIN (ANALYZE, BUFFERS)` is the only rigorous way to validate and quantify tuning gains."
* **Q: Why GIN instead of GiST for tags?**  
  * *Defense*: "GIN has faster read lookup times for static/read-heavy collections because posting lists are exact. GiST is lossy and requires rechecks on every match, though GiST has lower update overhead."
* **Q: How does `idx_orders_customer_placed` eliminate sorting?**  
  * *Defense*: "B-Trees are physically sorted. By indexing `(customer_id, placed_at DESC)`, tuples matching the customer are already ordered by descending date in the B-Tree leaf pages, avoiding an in-memory Quicksort node."
