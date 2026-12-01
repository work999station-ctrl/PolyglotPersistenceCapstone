# Polyglot Persistence Capstone Report
## *SoukTech* — An E-Commerce Marketplace on PostgreSQL 17 & MongoDB 8

**Course:** Advanced Databases (UEF11 · S1) — Final Capstone Project  
**Institution:** Université Constantine 2 · Academic Year 2026/2027  
**Team Members:** Seif & Zaki *(both contributed across the shared PostgreSQL core, MongoDB catalog, and tuning evaluation)*  
**Lab Environment:** Standard Course Docker Lab (`postgres:17`, `mongo:8`)

---

## Executive Summary

Modern real-world applications rarely fit a single data access pattern. An e-commerce marketplace must simultaneously guarantee **strict ACID transactional consistency** for money, inventory stock, and multi-tenant access control while serving **read-heavy, deeply nested, schema-varying product catalogs and customer reviews**.

**SoukTech** demonstrates **polyglot persistence** on one unified e-commerce domain using two specialized database engines running side-by-side in the standard course Docker lab:

1. **Component A — PostgreSQL 17 (Object-Relational Transactional Core):** Acts as the authoritative backbone for 7 core tables in Third Normal Form (3NF), enriched with Chapter 3 object-relational features (2 composite types, 2 array columns, and a 3-table audit inheritance hierarchy), PL/pgSQL business logic (2 domain functions, 2 audit triggers, and a concurrency-safe checkout procedure `sp_place_order` using `SELECT ... FOR UPDATE`), a live catalog view, a concurrently refreshable materialized view, and a least-privilege role + Row-Level Security (RLS) model.
2. **Component B — MongoDB 8 (Native Document Store):** Serves the polymorphic product catalog (`catalog_products`: 25,000 documents linked 1-to-1 to PostgreSQL via `pg_product_id`, `sku`, `category.id`, and `pg_seller_id`) and customer reviews (`product_reviews`: 20,000 documents — 45,000 documents total), queried through 6 native queries and aggregation pipelines backed by compound nested indexes (`IXSCAN`, `3–4 ms`).
3. **Component C — PostgreSQL Performance & Tuning Study:** Loads realistic scale via `generate_series` (**800,000 orders**, **1,439,999 order items**, **800,000 payments**, **25,000 products**), measures 3 representative queries with `EXPLAIN (ANALYZE, BUFFERS)` before and after targeted **B-Tree** and **GIN** indexes (cutting shared buffer I/O by **55.6%–99.9%** and speeding queries up by **3.5×–113×**), and quantifies both disk storage overhead (**+31.1%** on `orders`, **+107.3%** on `order_items`) and write amplification (**+97.8% / ~1.98× slower** inserts on 50,000 rows).

---

## 1. Domain Description & Polyglot Architecture

### 1.1 Business Context (*SoukTech* Marketplace)
*SoukTech* is an Algerian multi-vendor online marketplace connecting independent sellers (*Atlas Tech Store*, *Numidia Fashion House*, *Cirta Bookshop*, *Oran Home Essentials*, *Maghreb Gadgets*, plus 495 additional vendors) with registered buyers across Algerian wilayas. Sellers list items across diverse categories — **Laptops**, **Smartphones**, **Audio & Wearables**, **Men Clothing**, **Footwear**, **Technical Books**, and **Home & Kitchen** — while customers browse rich category specifications, compare variants and verified reviews, and check out using local payment rails (`cib`, `edahabia`, `card`, `cod`, `wallet`).

### 1.2 Why One Engine Is Not Enough
Analyzing *SoukTech*'s workloads reveals two fundamentally opposed requirements:

| Dimension | Transactional Core (PostgreSQL 17) | Rich Catalog & Reviews (MongoDB 8) |
| :--- | :--- | :--- |
| **Workload Profile** | Write-critical OLTP, strict invariants, money & stock | Read-heavy discovery, faceted filtering, nested display |
| **Schema Shape** | Stable, strongly typed, normalized 3NF relations | Polymorphic per category (CPU/RAM vs. fabric/size vs. ISBN) |
| **Consistency Needs** | Strict ACID, pessimistic row locks (`FOR UPDATE`), FKs | Eventual sync for display fields; authoritative price/stock checked in Postgres |
| **Security Model** | Fine-grained roles (`GRANT`/`REVOKE`) + Row-Level Security | Public catalog read + customer-scoped review writes |

### 1.3 Cross-Engine Integration & Request Flow
Both engines describe the **exact same domain** and stay linked through deterministic cross-engine identifiers (`pg_product_id` ↔ `products.product_id`, `sku` ↔ `products.sku`, `seller.pg_seller_id` ↔ `sellers.seller_id`, `category.id` ↔ `categories.category_id`, `pg_customer_id` ↔ `customers.customer_id`).

```mermaid
%%{init: {'theme': 'default', 'themeVariables': {'fontSize': '18px'}, 'flowchart': {'nodeSpacing': 50, 'rankSpacing': 55, 'padding': 18}}}%%
flowchart TD
    User["Shopper / Application Layer"]
    Mongo["MongoDB 8 (souktech_catalog): catalog_products + product_reviews"]
    PG["PostgreSQL 17 (advdb): products, orders, order_items, payments"]

    User -->|"1. Browse & filter nested specs / variants"| Mongo
    Mongo -->|"2. Return pg_product_id, specs, rating_summary"| User
    User -->|"3. Read live unit_price & stock_qty"| PG
    User -->|"4. Checkout: CALL sp_place_order [FOR UPDATE]"| PG
    PG -->|"5. Atomic stock decrement + payment + audit_event"| PG
    User -->|"6. Post verified review & update rating_summary"| Mongo
```

PostgreSQL remains the **sole source of truth** for `unit_price`, `stock_qty`, `orders`, and `payments`. Even though MongoDB caches `base_price` for fast range filtering on category pages, `sp_place_order` always reads the authoritative `unit_price` and locks `stock_qty` inside PostgreSQL at checkout time.

---

## 2. Component A — PostgreSQL Object-Relational Core

### 2.1 Entity-Relationship & Schema Diagram
All schema definitions live in `postgres/initdb/01_schema.sql`. The relational core comprises **7 normalized 3NF tables** plus a **3-table object-relational inheritance hierarchy** for system auditing:

#### Core Transactional 3NF Schema (7 Tables)

```mermaid
%%{init: {'theme': 'default', 'themeVariables': {'fontSize': '18px'}, 'er': {'fontSize': 16, 'entityPadding': 16, 'minEntityWidth': 150, 'layoutDirection': 'TB'}}}%%
erDiagram
    categories ||--o{ categories : "parent_id"
    categories ||--o{ products : "categorizes"
    sellers ||--o{ products : "lists"
    customers ||--o{ orders : "places"
    orders ||--|{ order_items : "contains"
    products ||--o{ order_items : "ordered_as"
    orders ||--|| payments : "settled_by"

    categories {
        int category_id PK
        varchar name UK
        varchar slug UK
        int parent_category_id FK
    }
    sellers {
        int seller_id PK
        varchar store_name UK
        contact_info_t contact
        address_t business_address
        numeric rating
        boolean is_verified
    }
    customers {
        int customer_id PK
        varchar full_name
        varchar email UK
        address_t default_address
        varchar loyalty_tier
    }
    products {
        int product_id PK
        int seller_id FK
        int category_id FK
        varchar sku UK
        varchar title
        numeric unit_price
        int stock_qty
        text_array tags
        boolean is_active
    }
    orders {
        bigint order_id PK
        int customer_id FK
        varchar status
        address_t shipping_address
        text_array flags
        numeric total_amount
        timestamptz placed_at
    }
    order_items {
        bigint order_item_id PK
        bigint order_id FK
        int product_id FK
        int quantity
        numeric unit_price_at_purchase
    }
    payments {
        bigint payment_id PK
        bigint order_id FK
        varchar payment_method
        numeric amount
        varchar payment_status
        timestamptz paid_at
    }
```

#### Object-Relational Audit Inheritance Hierarchy (3 Tables)

```mermaid
%%{init: {'theme': 'default', 'themeVariables': {'fontSize': '18px'}, 'er': {'fontSize': 16, 'entityPadding': 18, 'minEntityWidth': 170, 'layoutDirection': 'TB'}}}%%
erDiagram
    audit_event ||--o{ order_audit_event : "INHERITS"
    audit_event ||--o{ stock_audit_event : "INHERITS"

    audit_event {
        bigint event_id "DEFAULT nextval"
        text actor_role
        timestamptz occurred_at
        text reason
    }
    order_audit_event {
        bigint order_id
        varchar old_status
        varchar new_status
    }
    stock_audit_event {
        int product_id
        int old_qty
        int new_qty
    }
```

### 2.2 Normalization (3NF) & Integrity Constraints
Every core table satisfies Third Normal Form (1NF + 2NF + no transitive dependencies between non-key attributes):
- **Primary & Foreign Keys:** Every table has a surrogate identity primary key (`GENERATED ALWAYS AS IDENTITY`), with strict `ON DELETE RESTRICT` on business entities (`sellers`, `customers`, `products`) to prevent accidental history loss, and `ON DELETE CASCADE` on dependent line items (`order_items`, `payments`).
- **Meaningful `UNIQUE` Constraints:** Enforce domain uniqueness on `categories(name, slug)`, `sellers(store_name)`, `customers(email)`, `products(sku)`, `payments(order_id)` (1-to-1), and composite `UNIQUE (order_id, product_id)` on `order_items` so a product appears at most once per order.
- **Meaningful `CHECK` Constraints:** Enforce `unit_price > 0`, `stock_qty >= 0`, `quantity > 0`, `rating BETWEEN 0.00 AND 5.00`, `parent_category_id <> category_id`, valid domain enumerations (`status`, `loyalty_tier`, `payment_method`, `payment_status`), and structured composite validation `CHECK ((contact).email IS NOT NULL AND position('@' IN (contact).email) > 1)`.
- **Historical Snapshots & Deliberate Denormalization Defense:** `order_items.unit_price_at_purchase` is **not** a 3NF violation because a product's current `products.unit_price` changes over time while past invoices must remain immutable. Similarly, `orders.shipping_address` snapshots the buyer's address at purchase time, and `orders.total_amount` is an intentionally materialized invoice summary maintained atomically by `sp_place_order` via `fn_calculate_order_total()`.

### 2.3 Object-Relational Design Justifications (Chapter 3)
Rather than applying object-relational features blindly, each Chapter 3 feature is placed strictly where it simplifies the model without sacrificing relational integrity:

1. **Composite Types (`address_t`, `contact_info_t`):**
   ```sql
   CREATE TYPE address_t AS (
       street VARCHAR(150), city VARCHAR(80), wilaya VARCHAR(80),
       postal_code VARCHAR(12), country CHAR(2)
   );
   CREATE TYPE contact_info_t AS (
       email VARCHAR(150), phone VARCHAR(25), website_url VARCHAR(200)
   );
   ```
   - *Why composite here?* An address is a cohesive value object reused across `sellers.business_address`, `customers.default_address`, and `orders.shipping_address`. Storing it as a composite type avoids duplicating 5 loose columns across 3 tables while allowing an atomic 1-value snapshot from `customers.default_address` into `orders.shipping_address` inside `sp_place_order` — with zero extra joins.
2. **Collection / Array Columns (`products.tags TEXT[]`, `orders.flags TEXT[]`):**
   - *Why arrays instead of bridge tables?* Lightweight operational tags (`{'express', 'vip_insured', 'priority'}`) carry no extra attributes of their own and are always read with their parent row. Storing them as native `TEXT[]` arrays eliminates extra join tables and enables fast `@>` containment queries accelerated by PostgreSQL's **GIN** index (Component C).
3. **Table Inheritance (`audit_event` → `order_audit_event`, `stock_audit_event`):**
   - *Why inheritance on audit logs instead of `customers`/`sellers`?* In PostgreSQL, `PRIMARY KEY`, `UNIQUE`, and `FOREIGN KEY` constraints do **not** enforce uniqueness or referential integrity across inherited child tables, and `GENERATED ALWAYS AS IDENTITY` is not inherited by child tables. Placing `INHERITS` on `customers` or `sellers` would break foreign keys from `orders` and `products`.
   - Conversely, append-only audit logs are **never** referenced by foreign keys. Using `INHERITS (audit_event)` backed by a shared sequence (`DEFAULT nextval('audit_event_id_seq')`) lets administrators query `SELECT * FROM audit_event` for a unified timeline across the entire system, while `order_audit_event` and `stock_audit_event` each store their subtype-specific columns without sparse `NULL`s.

### 2.4 PL/pgSQL Business Logic (`03_logic_and_views.sql`)
- **Function 1 — `fn_calculate_order_total(p_order_id BIGINT)`:** Computes `COALESCE(SUM(quantity * unit_price_at_purchase), 0.00)` from `order_items`. Called inside `sp_place_order` to guarantee header totals match line items.
- **Function 2 — `fn_customer_lifetime_spend(p_customer_id INT)`:** Computes a customer's total spend across valid completed orders (`status IN ('paid', 'shipped', 'delivered')`) to drive loyalty analytics.
- **Triggers (`trg_audit_product_stock` & `trg_audit_order_status`):** Fire `AFTER UPDATE OF stock_qty ON products` and `AFTER UPDATE OF status ON orders`, automatically logging `CURRENT_USER`, timestamps, and old/new values into `stock_audit_event` and `order_audit_event`. Scoping triggers specifically to `UPDATE OF` ensures audit records capture real state changes without slowing down bulk historical seeding.
- **Procedure (`sp_place_order`):** Executes end-to-end transactional checkout (validation → row lock → stock decrement → order creation → line item insertion → total calculation → captured payment).

### 2.5 Transaction-Safety & Concurrency Control Argument (Chapters 1–2)
**Critical Operation:** Purchasing a limited-stock product (`sp_place_order`), exemplified by reference SKU `SKU-LAP-003` (`product_id = 15`, `stock_qty = 1`).

**Concurrency Anomaly Prevented:** **Lost Update** (resulting in overselling / negative inventory) under PostgreSQL's default `READ COMMITTED` isolation level.

Without explicit locking, two concurrent buyers (Session A and Session B) both read `stock_qty = 1`, both pass the `v_stock_qty >= p_quantity` check, and both attempt to decrement stock and confirm two paid orders for a single physical laptop.

**Mechanism Implemented:** Inside `sp_place_order`, we acquire a **pessimistic row-level exclusive lock** on the target product row before validating inventory:
```sql
SELECT unit_price, stock_qty, is_active
INTO v_unit_price, v_stock_qty, v_is_active
FROM products
WHERE product_id = p_product_id
FOR UPDATE;
```
Combined with the table-level invariant `CHECK (stock_qty >= 0)` as a second line of defense, PostgreSQL serializes competing buyers targeting the same SKU while leaving checkouts for *other* products completely unblocked:

```mermaid
%%{init: {'theme': 'default', 'themeVariables': {'fontSize': '18px'}, 'sequence': {'actorFontSize': 16, 'messageFontSize': 15, 'noteFontSize': 14, 'width': 180, 'height': 60, 'actorMargin': 40, 'messageMargin': 36}}}%%
sequenceDiagram
    participant S1 as Session 1 (Buyer 1)
    participant PG as PostgreSQL (SKU-LAP-003)
    participant S2 as Session 2 (Buyer 2)

    S1->>PG: BEGIN; CALL sp_place_order(1, 15, 1)
    PG-->>S1: FOR UPDATE lock acquired (stock = 1)
    S2->>PG: BEGIN; CALL sp_place_order(2, 15, 1)
    Note over PG,S2: Session 2 BLOCKS waiting for lock
    S1->>PG: Decrement stock = 0, insert order, COMMIT
    PG-->>S1: Order created (lock released)
    Note over PG,S2: Session 2 wakes up & reads stock = 0
    PG-->>S2: ERROR P0002: Insufficient stock
    S2->>PG: ROLLBACK
```

*Why `FOR UPDATE` instead of `SERIALIZABLE`?* `SERIALIZABLE` (SSI) uses optimistic serialization failure retries, forcing application-side retry loops under high contention on flash-sale SKUs. Row-level `FOR UPDATE` under `READ COMMITTED` cleanly serializes only transactions touching the exact same `product_id` without aborting unrelated concurrent transactions.

### 2.6 Views & Materialized Views
- **Live View (`v_active_catalog`):** Joins `products`, `categories`, and `sellers` filtered to `is_active = TRUE AND stock_qty > 0`, presenting a clean read interface to catalog consumers and the `app_read` role.
- **Materialized View (`mv_daily_category_sales`):** Pre-aggregates daily order count, units sold, and revenue per category across 800,000 orders and 1.44 million line items. A unique index `idx_mv_daily_category_sales_pk (sale_date, category_id)` allows zero-downtime refreshes via `REFRESH MATERIALIZED VIEW CONCURRENTLY mv_daily_category_sales;`.

### 2.7 Security Model: Roles, `GRANT`/`REVOKE`, and Row-Level Security (Chapter 7)
Implemented in `postgres/initdb/04_security.sql` following the **Principle of Least Privilege**:

1. **Lockdown Default Access:** `REVOKE ALL ON ALL TABLES / SEQUENCES / FUNCTIONS / PROCEDURES IN SCHEMA public FROM PUBLIC;` removes implicit access.
2. **Three Separation-of-Duties Roles:**
   - **`app_read`:** `SELECT` only on `categories`, `sellers`, `products`, `v_active_catalog`, and `mv_daily_category_sales`. **Zero access** to `customers` PII, `orders`, `payments`, or audit tables, and zero write permissions.
   - **`app_write`:** Application checkout role with `SELECT` on transactional tables, column-restricted `GRANT UPDATE (stock_qty) ON products` (cannot alter product prices or titles!), `INSERT`/`UPDATE` on `orders`, `INSERT` on `order_items`, `payments`, and audit child tables, and `EXECUTE` on `sp_place_order`.
   - **`app_admin`:** Full administrative privileges on schema objects plus `BYPASSRLS` for operations and auditing.
3. **Row-Level Security (RLS) on `orders`:**
   ```sql
   ALTER TABLE orders ENABLE ROW LEVEL SECURITY;

   CREATE POLICY orders_customer_select ON orders FOR SELECT TO app_write
       USING (customer_id = NULLIF(current_setting('app.current_customer_id', TRUE), '')::INT);
   ```
   Matching `FOR INSERT` (`WITH CHECK`) and `FOR UPDATE` (`USING` + `WITH CHECK`) policies ensure that an application session acting as `app_write` with `SET LOCAL app.current_customer_id = '1'` can **only** view, create, or modify Customer 1's orders. Live verification (`postgres/demo_component_a.sql`) confirmed `app_read` receives `permission denied` on `customers`, and Customer 1 sees 81 own orders with **`0` leaked rows** from other customers.

---

## 3. Component B — MongoDB Native Document Store

### 3.1 Native Document Modeling (`souktech_catalog`)
Rather than copying SQL tables into MongoDB, `mongo/01_seed_catalog.js` applies two canonical MongoDB schema patterns across **45,000 documents**:

1. **`catalog_products` (25,000 documents — Polymorphic + Extended Reference + Computed Patterns):**
   - Linked 1-to-1 with PostgreSQL's 25,000 products (`pg_product_id` `1..25000`, identical `sku`, `seller.pg_seller_id`, `category.id`, `base_price`, and `is_active`).
   - Category hierarchy in MongoDB deterministically mirrors PostgreSQL's parent-child tree (`resolveCategoryTemplate(pgCategoryId)` maps `Subcategory 11..100` to their exact parent `(id % 10) + 1`).
   - Each category embeds its own authentic nested `specs` schema plus an embedded `variants` array and a pre-computed `rating_summary`:

   ```json
   {
     "pg_product_id": 1,
     "sku": "SKU-LAP-001",
     "title": "ThinkBook 14 Gen 6 Laptop",
     "category": { "id": 5, "name": "Laptops", "slug": "laptops", "parent": "electronics" },
     "seller": { "pg_seller_id": 1, "store_name": "Atlas Tech Store", "verified": true },
     "base_price": 145000,
     "tags": ["laptop", "ultrabook", "work", "nvme"],
     "specs": {
       "brand": "Lenovo",
       "cpu": { "model": "Core Ultra 5 125U", "cores": 12, "base_ghz": 1.3 },
       "ram_gb": 16,
       "storage": { "type": "NVMe", "capacity_gb": 512 },
       "display": { "size_in": 14.0, "resolution": "1920x1200", "refresh_hz": 60 },
       "ports": ["USB-C", "HDMI 2.1", "USB-A", "RJ45"]
     },
     "variants": [
       { "variant_sku": "SKU-LAP-001-16-512", "attributes": { "color": "Arctic Grey", "ram_gb": 16, "storage_gb": 512 }, "price_delta": 0, "available": true },
       { "variant_sku": "SKU-LAP-001-32-1T", "attributes": { "color": "Arctic Grey", "ram_gb": 32, "storage_gb": 1024 }, "price_delta": 28000, "available": true }
     ],
     "rating_summary": { "avg": 3.8, "count": 5 },
     "is_active": true
   }
   ```
   By contrast, a Clothing product stores `specs: { material, fit, season, care_instructions: [...] }`, and a Technical Book stores `specs: { isbn, authors: [...], publisher, pages, topics: [...] }`.

2. **`product_reviews` (20,000 documents — Avoiding Unbounded Array Growth):**
   - Stores customer reviews referencing `pg_product_id` and `pg_customer_id`, with `verified_purchase`, `rating`, `pros` / `cons` arrays, `helpful_votes`, and optional embedded `seller_reply`.
   - *Design Justification:* Embedding an unbounded `reviews[]` array directly inside `catalog_products` is a classic MongoDB anti-pattern — viral products accumulating thousands of reviews bloat documents toward MongoDB's **16 MB BSON limit** and trigger costly storage relocations on every write. Keeping full reviews in `product_reviews` while maintaining a compact `rating_summary` on `catalog_products` gives 1-query catalog reads *and* unbounded review scalability.

### 3.2 Six Meaningful Queries & Native Index Verification (`mongo/02_queries.js`)

| Query | MongoDB Feature Demonstrated | Marketplace Business Question |
| :---: | :--- | :--- |
| **Q1** | Nested dot-notation filter (`specs.ram_gb`, `specs.storage.type`) + sort + projection | Find active Laptops with `>= 16 GB` RAM and `NVMe` storage, cheapest first |
| **Q2** | Embedded array `$elemMatch` | Find Fashion/Footwear with an **in-stock** variant in `Black`, size `L` or `42`, and `price_delta <= 500` |
| **Q3** | Multikey array `$all` + nested numeric sort | Top-rated gear carrying both `"wireless"` and `"bluetooth"` tags with `rating_summary.avg >= 4.0` |
| **Q4** | Aggregation Pipeline (`$match` → `$group` → `$project` → `$sort`) | Category pricing analytics: product count, min/avg/max price, and average rating per category |
| **Q5** | Aggregation Pipeline (`$match` → `$unwind` → `$group` → `$sort`) | Unwind `pros[]` across verified 4–5★ reviews to rank top praised features (e.g., `"fast delivery"`: 1,769 mentions) |
| **Q6** | Cross-Collection Aggregation (`$lookup` with correlated sub-pipeline) | Join top most-reviewed `catalog_products` with `product_reviews` to compare overall vs. verified-only ratings |

**Native Index Verification (`explain("executionStats")` on Q1):**  
Eight native indexes were created (including compound nested index `{ "specs.ram_gb": 1, "specs.storage.type": 1 }`, multikey `{ tags: 1 }`, and `{ pg_product_id: 1 }` unique). Executing Q1 live confirmed:
- **Plan:** `FETCH` ← `IXSCAN` (no `COLLSCAN`!)
- **Performance:** **`4 ms`**, examining only **`2,554` documents** out of `25,000` to return `2,411` matching laptops.

**Cross-Engine Verification (`mongo/03_polyglot_check.js`):**  
Querying Product `#1` (`SKU-LAP-001`, `145,000.00`, `Atlas Tech Store`) and Product `#1000` (`SKU-0001000`, `37,155.00`, `Atlas Tech Store`, Electronics/Laptops) side-by-side confirmed identical identity, SKU, seller, category parent, and price across PostgreSQL and MongoDB, with PostgreSQL serving live `stock_qty` (`12` and `80`) and MongoDB serving nested `specs` and `rating_summary`.

### 3.3 Why MongoDB Beats PostgreSQL for This Sub-Domain (Justification)
1. **Access Pattern:** Marketplace browsing is read-heavy and polymorphic: shoppers filter on deeply nested, category-specific fields (`specs.storage.type`, `variants` matching color + size + stock) and load a complete product sheet in a single low-latency read. Onboarding new categories frequently adds brand-new attributes without touching legacy products.
2. **Why MongoDB Fits:** MongoDB's document model supports the Polymorphic Pattern natively — dot-notation queries, `$elemMatch` on variant subdocuments, multikey/nested indexes, and expressive aggregation pipelines (`$unwind`, `$lookup`) execute cleanly without schema migrations or multi-table reassembly.
3. **What Would Be Lost in PostgreSQL:** Modeling heterogeneous specs in normalized 3NF tables forces either (a) a sparse table full of `NULL` columns, (b) dozens of category-specific subtype tables requiring `ALTER TABLE` DDL migrations for every new vertical, or (c) an **Entity-Attribute-Value (EAV)** table that destroys strong typing and turns multi-attribute filters into slow multi-way self-joins. Even PostgreSQL `JSONB` suffers from full-value MVCC rewrites when appending nested fields (like a `seller_reply`), lacks MongoDB's native pipeline ergonomics for nested arrays, and would mix heavy catalog-search read load directly onto the same engine protecting ACID checkout transactions.

---

## 4. Component C — PostgreSQL Performance & Tuning Study

### 4.1 Volume Generation & Benchmark Methodology
A performance study on fewer than 10,000 rows is meaningless because PostgreSQL's planner defaults to sequential scans regardless of available indexes. Using set-based `generate_series` in `postgres/initdb/05_seed_volume.sql`, we populated:

| Table | Role | Verified Row Count | Physical Heap Size |
| :--- | :--- | ---: | ---: |
| `categories` | Lookup / Hierarchy | **100** | 16 kB |
| `sellers` | Marketplace Vendors | **500** | 120 kB |
| `customers` | Registered Buyers | **10,000** | 1,704 kB |
| `products` | Catalog SKUs | **25,000** | 3,824 kB |
| **`orders`** | **Main Event Table** | **800,000** | **137 MB** |
| **`order_items`** | **Normalized Line Items** | **1,439,999** | **83 MB** |
| `payments` | Transaction Ledger | **800,000** | 59 MB |

To ensure reproducible, steady-state benchmarks with zero mid-load dirty-buffer distortion, we ran `CHECKPOINT;`, dropped all secondary tuning indexes (`01_explain_before_tuning.sql`), ran `ANALYZE`, captured baseline `EXPLAIN (ANALYZE, BUFFERS, VERBOSE, SETTINGS)` plans, applied targeted indexes (`02_apply_indexes.sql`), re-analyzed, re-captured plans (`03_explain_after_tuning.sql`), and ran quantitative trade-off benchmarks (`04_tradeoff_benchmarks.sql`).

### 4.2 Detailed Query-by-Query Analysis

#### Query 1 — Customer Order History (Composite B-Tree Index)
```sql
SELECT order_id, customer_id, status, placed_at, total_amount
FROM orders
WHERE customer_id = 4287
  AND status IN ('paid', 'shipped', 'delivered')
  AND placed_at >= NOW() - INTERVAL '180 days'
ORDER BY placed_at DESC;
```
- **Before Tuning:** `Gather Merge` → `Sort` → `Parallel Seq Scan on orders` (2 workers). Scanned the entire 137 MB table (**17,615 shared buffers**: 395 hit, 17,220 read) to return 13 rows in **24.553 ms**.
- **Index Added:** `CREATE INDEX IF NOT EXISTS idx_orders_customer_placed ON orders (customer_id, placed_at DESC);`  
  *Column-order rationale:* Following the B-Tree equality-before-range rule, `customer_id` (`=`) narrows 800,000 rows to ~80 rows immediately, and `placed_at DESC` (`>=`) slices directly to the 19 rows within 180 days. Reversing the columns would scatter Customer `#4287` across ~200,000 recent orders.
- **After Tuning:** `Sort (25 kB)` → `Bitmap Heap Scan (exact=19 blocks)` → `Bitmap Index Scan on idx_orders_customer_placed` (3 index buffers). Touched only **25 shared buffers** (**-99.86%**) in **0.217 ms** (**113× faster**). PostgreSQL intentionally selected `Bitmap Heap Scan` + a tiny 25 kB in-memory sort rather than direct `Index Scan` because the 19 matching tuples sit across 19 scattered heap pages and physical-order bitmap reads avoid random disk seeks.

#### Query 2 — Priority Insured Order Dispatch (Mandatory GIN Index on `orders.flags`)
```sql
SELECT order_id, customer_id, status, total_amount, flags, placed_at
FROM orders
WHERE flags @> ARRAY['priority', 'vip_insured']::TEXT[]
  AND status IN ('paid', 'shipped')
ORDER BY placed_at DESC
LIMIT 50;
```
- **Before Tuning:** `Limit` → `Sort (top-N heapsort)` → `Gather` → `Parallel Seq Scan on orders` (2 workers). Evaluated `@>` row-by-row across all 800,000 orders (**17,821 shared buffers**) in **41.051 ms**.
- **Index Added:** `CREATE INDEX IF NOT EXISTS idx_orders_flags_gin ON orders USING gin (flags);`  
  *Why GIN?* B-Trees index arrays as monolithic scalar values and cannot answer element containment (`@>`). A **GIN (Generalized Inverted Index)** indexes each distinct tag (`'priority'`, `'vip_insured'`) with a posting list of row TIDs and intersects those lists in memory.
- **After Tuning:** `Limit` → `Sort` → `Bitmap Heap Scan (exact=1,600 blocks)` → `Bitmap Index Scan on idx_orders_flags_gin`. The GIN lookup itself examined only **5 index buffers in `0.518 ms`**, cutting total query buffers to **1,605** (**-91.0%**) and total execution time to **7.607 ms** (**5.4× faster**).

#### Query 3 — Seller Quarterly Revenue Aggregation (Foreign Key B-Tree Joins)
```sql
SELECT p.product_id, p.title, c.name AS category_name,
       COUNT(oi.order_item_id) AS total_order_items,
       SUM(oi.quantity) AS units_sold,
       SUM(oi.quantity * oi.unit_price_at_purchase) AS gross_revenue
FROM order_items oi
JOIN orders o     ON o.order_id = oi.order_id
JOIN products p   ON p.product_id = oi.product_id
JOIN categories c ON c.category_id = p.category_id
WHERE p.seller_id = 42
  AND o.status IN ('paid', 'shipped', 'delivered')
  AND o.placed_at >= NOW() - INTERVAL '120 days'
GROUP BY p.product_id, p.title, c.name
ORDER BY gross_revenue DESC;
```
- **Before Tuning:** Because PostgreSQL does **not** automatically index foreign keys, missing indexes on `products(seller_id)` and `order_items(product_id)` forced `Parallel Seq Scan on order_items` (1,439,999 rows) + `Seq Scan on products` (25,000 rows) + `Hash Join`, touching **18,486 buffers** (11,989 disk reads) in **67.906 ms**.
- **Indexes Added:** `idx_products_seller_id ON products (seller_id)` and `idx_order_items_product_id ON order_items (product_id)`.  
  *(Plan-audit optimization: We intentionally excluded an extra `orders(placed_at, status)` index after observing that PostgreSQL always probes `orders` via `orders_pkey (order_id)` inside the Nested Loop — avoiding an unused index that would waste storage and hurt writes.)*
- **After Tuning:** `GroupAggregate` → `Nested Loop` using `Bitmap Index Scan on idx_products_seller_id` (50 products, 2 buffers) → `Bitmap Index Scan on idx_order_items_product_id` (1,600 line items out of 1.44M!) → `Index Scan using orders_pkey`. Reduced total buffers to **8,213** (**-55.6%**), cut physical disk reads by **86.2%** (`11,989 → 1,654`), and lowered latency to **19.332 ms** (**3.5× faster**, single-threaded).

### 4.3 Master Before / After Performance Table (Live Measured)

| Query | Workload | Before Plan | After Plan | Before Buffers | After Buffers | Before Time | After Time | Speedup |
| :---: | :--- | :--- | :--- | :---: | :---: | :---: | :---: | :---: |
| **Q1** | Customer Order History | Parallel Seq Scan + Sort | Bitmap Index Scan (`idx_orders_customer_placed`) | 17,615 | **25** (-99.9%) | 24.553 ms | **0.217 ms** | **113×** |
| **Q2** | Array Containment (`@>`) | Parallel Seq Scan + Top-N Sort | Bitmap Index Scan (`idx_orders_flags_gin`) | 17,821 | **1,605** (-91.0%) | 41.051 ms | **7.607 ms** | **5.4×** |
| **Q3** | Seller 4-Table Revenue Join | Parallel Seq Scan (`order_items`, `products`) | Bitmap Index Scans (`seller_id`, `product_id`) + Nested Loop | 18,486 | **8,213** (-55.6%) | 67.906 ms | **19.332 ms** | **3.5×** |

*(Note: With PostgreSQL 17's default `max_parallel_workers_per_gather = 2` on NVMe SSD storage, parallel baselines split full-table scan CPU work across 3 processes (~60–185 ms cumulative worker work). Even against parallel baselines, our 4 targeted indexes eliminate 55.6%–99.9% of shared buffer touches while running completely single-threaded.)*

### 4.4 Quantitative Index Trade-Off Analysis (`04_tradeoff_benchmarks.sql`)

Indexes dramatically accelerate reads at the expense of **storage footprint** and **write amplification**:

1. **Disk Storage Overhead (Measured via `pg_relation_size` / `pg_indexes_size`):**

   | Table | Rows | Heap Size | Index Size | Total Size | Index Overhead |
   | :--- | ---: | ---: | ---: | ---: | ---: |
   | `orders` | 800,000 | 137 MB | 43 MB | 180 MB | **+31.06%** |
   | `order_items` | 1,439,999 | 83 MB | **89 MB** | 172 MB | **+107.31%** |
   | `products` | 25,000 | 3,824 kB | 1,544 kB | 5,408 kB | **+40.38%** |
   | `customers` | 10,000 | 1,704 kB | 1,080 kB | 2,824 kB | **+63.38%** |

   Notably, on `order_items`, total index size (**89 MB**: `uq_order_product` 48 MB + `order_items_pkey` 31 MB + `idx_order_items_product_id` 9.8 MB) **exceeds the table heap itself (83 MB)**. By contrast, our GIN index `idx_orders_flags_gin` occupies only **1,328 kB** across 800,000 rows because low-cardinality array tags compress heavily into GIN posting trees.

2. **Write Amplification (`INSERT` Latency Benchmark — 50,000 `orders` Rows):**

   | Configuration | Rows Inserted | Measured Time | Throughput |
   | :--- | ---: | ---: | ---: |
   | Unindexed (`PRIMARY KEY` only) | 50,000 | **376.334 ms** | ~132,861 rows/sec |
   | Indexed (`PK` + Composite B-Tree + GIN on `flags`) | 50,000 | **744.375 ms** | ~67,170 rows/sec |
   | **Measured Penalty** | — | **+368.0 ms (+97.8%)** | **~1.98× slower writes** |

   Every new `INSERT` into `orders` must update the heap, rebalance two B-Tree indexes, and append entries to the GIN pending list (`fastupdate`), nearly doubling bulk insert latency. This empirically proves why indexing every column indiscriminately is harmful on write-heavy OLTP tables.

*(Note on Optional Citus Bonus: The standard course `docker-compose.yml` provides `postgres:17`, `mongo:8`, `neo4j:5`, and `cassandra:5` without a `citus` profile or Citus extension. In compliance with Ground Rule 2 — not modifying engine versions or lab services — the optional Citus distribution bonus was omitted.)*

---

## 5. Reproducibility & End-to-End Verification

Every component rebuilds cleanly from a wiped state on the unmodified course lab:

```bash
# 1. Clean wipe and rebuild of PostgreSQL 17 (01..05 initdb) & MongoDB 8
docker compose --profile sql --profile doc down -v
docker compose --profile sql --profile doc up -d --wait

# 2. Verify Component A (OR types, views, functions, app_read denial, RLS, sp_place_order, inheritance)
docker exec -i advdb-postgres psql -U student -d advdb -v ON_ERROR_STOP=1 < postgres/demo_component_a.sql

# 3. Verify Component B (45k MongoDB docs, 6 queries, IXSCAN proof, cross-engine sync)
./mongo/run_mongo_demo.sh          # or: powershell -ExecutionPolicy Bypass -File .\mongo\run_mongo_demo.ps1

# 4. Verify Component C (Before -> Indexes -> After -> Storage & Write Trade-Offs)
./component_c/run_benchmark.sh     # or: powershell -ExecutionPolicy Bypass -File .\component_c\run_benchmark.ps1
```

Clean-room testing caught and resolved several subtle PostgreSQL/MongoDB edge cases before submission: (1) Docker Compose profiles require passing `--profile sql --profile doc` to `down -v` to actually wipe named volumes; (2) PostgreSQL `GENERATED ALWAYS AS IDENTITY` is not inherited by `INHERITS` child tables (fixed via shared `audit_event_id_seq`); (3) PostgreSQL `CREATE TABLE ... (LIKE ... INCLUDING DEFAULTS)` does not copy identity columns unless `INCLUDING IDENTITY` is specified; and (4) `mongosh` piped STDIN enters interactive REPL mode (solved cleanly via `docker cp` + `mongosh --file`).

---

## 6. Critical Reflection — What We Would Change in Production

If *SoukTech* were evolving from a university capstone into a high-traffic production marketplace, we would prioritize five architectural improvements:

1. **Change Data Capture (CDC) / Transactional Outbox for Cross-Engine Sync:** Right now, PostgreSQL and MongoDB are synchronized deterministically by seed scripts and application-level dual-writes. In production, dual-writes risk partial failures (a price updated in PostgreSQL failing to update in MongoDB). We would adopt the **Transactional Outbox Pattern** (writing product update events to a PostgreSQL outbox table inside the same ACID transaction, streamed asynchronously to MongoDB via Debezium/Kafka).
2. **Multi-Item Cart Checkout & Deadlock Prevention in `sp_place_order`:** Currently `sp_place_order` checks out one SKU per call. Extending it to accept an array of `(product_id, qty)` pairs requires acquiring `SELECT ... FOR UPDATE` locks in **deterministic ascending `product_id` order** (`ORDER BY product_id`) to eliminate circular wait deadlocks when two shoppers buy overlapping carts simultaneously.
3. **Range Partitioning on `orders` by `placed_at`:** At tens of millions of orders, keeping all historical data in one heap bloats B-Tree indexes and slows `VACUUM`. Declarative monthly range partitioning (`PARTITION BY RANGE (placed_at)`) would allow instant partition pruning on recent-order queries and zero-overhead archival of multi-year history.
4. **Adding a Third Store (Neo4j) for Co-Purchase Recommendations:** Our polyglot architecture cleanly solves transactions (PostgreSQL) and polymorphic catalog search (MongoDB); adding **Neo4j** for *"Customers who bought X also bought Y"* graph traversals would showcase a three-engine polyglot architecture without overloading SQL joins.
5. **Hardening RLS with Dedicated Login Roles & `FORCE ROW LEVEL SECURITY`:** In production, the application service account would connect directly as a non-owner `LOGIN` role inheriting `app_write` (never `student`), and `FORCE ROW LEVEL SECURITY` would prevent accidental table-owner RLS bypasses.

---

## 7. References
- Université Constantine 2 — *Advanced Databases (UEF11)* Course Notes & Lab Environment (Chapters 1–7, 2026/2027).
- PostgreSQL Global Development Group — *PostgreSQL 17 Official Documentation* (Composite Types, Inheritance, MVCC & Row-Level Locking, Row Security Policies, GIN Indexes, `EXPLAIN`).
- MongoDB, Inc. — *MongoDB 8.0 Manual* (Data Modeling Patterns: Polymorphic, Extended Reference, Computed; Aggregation Pipeline `$elemMatch`, `$unwind`, `$lookup`).
- M. Kleppmann — *Designing Data-Intensive Applications*, O'Reilly Media (Transactions, Lost Updates, Storage Engines & B-Trees).
