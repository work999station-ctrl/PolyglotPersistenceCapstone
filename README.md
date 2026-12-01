# Polyglot Persistence Capstone — SoukTech Marketplace

**Advanced Databases (UEF11) · Final Capstone Project · Université Constantine 2 · 2026/2027**  
**Team**: Zaki (Component C: Performance & Index Tuning) & Seif (Component B: MongoDB Document Store) — Shared Component A Core

---

## Overview

**SoukTech** is an Algerian e-commerce marketplace built as a **polyglot persistence** architecture on the standard course Docker lab:

- **Component A — PostgreSQL 17 (Object-Relational Core):** Authoritative transactional backbone holding normalized 3NF tables, composite types (`address_t`, `contact_info_t`), arrays (`tags`, `flags`), table inheritance (`audit_event` → `order_audit_event` / `stock_audit_event`), PL/pgSQL functions, audit triggers, a concurrency-safe checkout procedure (`sp_place_order` using `SELECT ... FOR UPDATE`), views & materialized views, and least-privilege roles with Row-Level Security (RLS).
- **Component B — MongoDB 8 (Native Document Store):** Handles the polymorphic product catalog (`catalog_products`: 25,000 documents aligned 1-to-1 with PostgreSQL via `pg_product_id`, `sku`, `category.id`, and `pg_seller_id`) with nested category-specific `specs` and embedded `variants`, plus `product_reviews` (20,000 customer review documents, total 45,000 docs).
- **Component C — PostgreSQL Performance & Tuning Study:** Benchmarks 3 representative queries with `EXPLAIN (ANALYZE, BUFFERS)` before and after B-Tree & GIN indexes on **800,000 orders** and **1,439,999 order items**, plus live disk storage and write-amplification measurements, an all-in-one oral defense live demo, and a presentation deck.

---

## ER / Schema Diagram (PostgreSQL Core)

### Core Transactional 3NF Schema (7 Tables)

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

### Object-Relational Audit Inheritance Hierarchy (3 Tables)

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

---

## Repository Structure

```text
PolyglotPersistenceCapstone/
├── docker-compose.yml                  # Standard course lab (Postgres 17, Mongo 8, Neo4j 5, Cassandra 5)
├── README.md                           # Master evaluation guide, ER diagrams & exact marker commands
├── report/                             # Written Capstone Report
│   └── CAPSTONE_REPORT.md              # Full 8-15 page report (domain, ER, A/B/C, security, tuning, reflection)
├── postgres/                           # COMPONENT A: Object-Relational PostgreSQL Core
│   ├── demo_component_a.sql            # Repeatable Component A live verification script (OR, Views, RLS, SP)
│   └── initdb/                         # Auto-executed in alphabetical order on fresh Postgres startup
│       ├── 01_schema.sql               # 3NF tables, composite types, arrays, inheritance
│       ├── 02_seed_reference.sql       # Hand-crafted reference rows (15 SKUs, 5 sellers, etc.)
│       ├── 03_logic_and_views.sql      # PL/pgSQL functions, triggers, sp_place_order, views
│       ├── 04_security.sql             # Roles (app_read/write/admin), GRANT/REVOKE, RLS
│       └── 05_seed_volume.sql          # Volume generator (25k products, 800k orders, 1.44M items)
├── mongo/                              # COMPONENT B: Native MongoDB Catalog & Reviews
│   ├── 01_seed_catalog.js              # Seeds 25k catalog_products + 20k product_reviews & native indexes
│   ├── 02_queries.js                   # 6 meaningful queries (nested, $elemMatch, $all, $group, $unwind, $lookup)
│   ├── 03_polyglot_check.js            # Cross-engine consistency inspection helper (Product #1 & #1000)
│   ├── run_mongo_demo.ps1              # Windows PowerShell automated Component B + cross-engine demo runner
│   ├── run_mongo_demo.sh               # Linux/macOS automated Component B + cross-engine demo runner
│   └── JUSTIFICATION.md                # Written justification (access pattern, why MongoDB, Postgres trade-offs)
└── component_c/                        # COMPONENT C: Performance & Index Tuning Study
    ├── 00_live_demo.sql                # All-in-one live oral defense demo script
    ├── 01_explain_before_tuning.sql    # Drops Component C indexes & captures unindexed EXPLAIN (ANALYZE, BUFFERS)
    ├── 02_apply_indexes.sql            # Adds targeted B-Tree & Inverted GIN indexes (idempotent)
    ├── 03_explain_after_tuning.sql     # Captures indexed EXPLAIN (ANALYZE, BUFFERS)
    ├── 04_tradeoff_benchmarks.sql      # Quantitative storage & 50k-row write amplification benchmarks
    ├── results_before_tuning.txt       # Captured baseline EXPLAIN (ANALYZE, BUFFERS) logs
    ├── results_indexing.txt            # Captured index build timings and catalog statistics logs
    ├── results_after_tuning.txt        # Captured tuned EXPLAIN (ANALYZE, BUFFERS) logs
    ├── results_tradeoffs.txt           # Captured heap vs index sizes and write penalty logs
    ├── run_benchmark.sh                # Linux/macOS automated benchmark runner
    ├── run_benchmark.ps1               # Windows PowerShell automated benchmark runner
    ├── PERFORMANCE_REPORT.md           # Measured results, before/after tables & trade-off analysis
    └── SLIDES_COMPONENT_C.md           # Presentation slides for Component C oral defense
```

---

## Quickstart & Clean Rebuild (For Markers)

> **Important:** Because `docker-compose.yml` uses Compose profiles (`sql`, `doc`), include `--profile sql --profile doc` in `down -v` so both containers and their data volumes are cleanly wiped before rebuilding. Wait until `docker logs advdb-postgres` finishes running `05_seed_volume.sql` (about 25–35 seconds for 800k orders & 1.44M order items).

```bash
# 1. Stop and wipe existing PostgreSQL & MongoDB volumes
docker compose --profile sql --profile doc down -v

# 2. Boot PostgreSQL 17 (auto-runs postgres/initdb/01..05) and MongoDB 8
docker compose --profile sql --profile doc up -d --wait

# 3. Confirm initdb completed and verify containers are healthy
docker compose --profile sql --profile doc ps
docker logs advdb-postgres --tail 10
```

---

## Running Component A (PostgreSQL Core Verification)

Runs all Component A checks (composite types, arrays, views, materialized view, PL/pgSQL functions, `app_read` permission denial, `app_write` Row-Level Security, `sp_place_order` oversell prevention, audit trigger, and `audit_event` inheritance) inside rollback blocks so the database stays clean:

- **Windows (PowerShell):**
  ```powershell
  Get-Content .\postgres\demo_component_a.sql -Raw | docker exec -i advdb-postgres psql -U student -d advdb -v ON_ERROR_STOP=1
  ```
- **Linux / macOS (Bash):**
  ```bash
  docker exec -i advdb-postgres psql -U student -d advdb -v ON_ERROR_STOP=1 < postgres/demo_component_a.sql
  ```

*(See the bottom comments of [postgres/demo_component_a.sql](postgres/demo_component_a.sql) for the live 2-terminal `FOR UPDATE` concurrency lock demo.)*

---

## Running Component B (MongoDB Catalog & Reviews)

### Automated Runner (Seeds 45,000 docs, runs 6 queries + index check, and verifies cross-engine sync with PostgreSQL):

- **Windows (PowerShell):**
  ```powershell
  powershell -ExecutionPolicy Bypass -File .\mongo\run_mongo_demo.ps1
  ```
- **Linux / macOS (Bash):**
  ```bash
  chmod +x mongo/run_mongo_demo.sh
  ./mongo/run_mongo_demo.sh
  ```

### Manual Step-by-Step via `mongosh`:

1. **Seed MongoDB (`souktech_catalog`: 25,000 products + 20,000 reviews + indexes):**
   ```bash
   docker cp mongo/01_seed_catalog.js advdb-mongo:/tmp/01_seed_catalog.js
   docker exec advdb-mongo mongosh -u student -p student --authenticationDatabase admin --quiet --file /tmp/01_seed_catalog.js
   ```

2. **Run all 6 meaningful queries (nested filter, `$elemMatch`, `$all`, `$group`, `$unwind`, `$lookup`) + index verification:**
   ```bash
   docker cp mongo/02_queries.js advdb-mongo:/tmp/02_queries.js
   docker exec advdb-mongo mongosh -u student -p student --authenticationDatabase admin --quiet --file /tmp/02_queries.js
   ```

See [mongo/JUSTIFICATION.md](mongo/JUSTIFICATION.md) for the architectural justification.

---

## Running Component C (PostgreSQL Performance & Tuning Study)

### Option 1: Single-Command Automated Benchmark

- **Windows (PowerShell):**
  ```powershell
  powershell -ExecutionPolicy Bypass -File .\component_c\run_benchmark.ps1
  ```
- **Linux / macOS (Bash):**
  ```bash
  chmod +x component_c/run_benchmark.sh
  ./component_c/run_benchmark.sh
  ```

### Option 2: Live Oral Defense Demo

Run the all-in-one live script in `psql`:
```bash
docker exec -i advdb-postgres psql -U student -d advdb < component_c/00_live_demo.sql
```

### Option 3: Manual Step-by-Step via `psql`

1. **Capture Plans Before Tuning (Unindexed Baseline):**
   ```bash
   docker exec -i advdb-postgres psql -U student -d advdb < component_c/01_explain_before_tuning.sql
   ```
2. **Apply B-Tree and Inverted GIN Indexes:**
   ```bash
   docker exec -i advdb-postgres psql -U student -d advdb < component_c/02_apply_indexes.sql
   ```
3. **Capture Plans After Tuning (Indexed Speedup):**
   ```bash
   docker exec -i advdb-postgres psql -U student -d advdb < component_c/03_explain_after_tuning.sql
   ```
4. **Measure Trade-Offs (Storage Footprint & Write Amplification):**
   ```bash
   docker exec -i advdb-postgres psql -U student -d advdb < component_c/04_tradeoff_benchmarks.sql
   ```

---

## Component C Key Findings Summary (Live Measured on PostgreSQL 17)

| Query | Workload | Before Plan | After Plan | Before Buffers | After Buffers | Before Time | After Time | Speedup |
| :---: | :--- | :--- | :--- | :---: | :---: | :---: | :---: | :---: |
| **Q1** | Customer Order History (`customer_id`, date range) | Parallel Seq Scan + Sort | Bitmap Index Scan (`idx_orders_customer_placed`) | 17,615 | **25** (-99.9%) | 24.553 ms | **0.217 ms** | **113×** |
| **Q2** | Flag Containment (`orders.flags @>`) | Parallel Seq Scan + Top-N Sort | Bitmap Index Scan (`idx_orders_flags_gin`) | 17,821 | **1,605** (-91.0%) | 41.051 ms | **7.607 ms** | **5.4×** |
| **Q3** | Seller Revenue (4-Table Join over 1.44M items) | Parallel Seq Scan (`order_items`, `products`) | Bitmap Index Scans (`seller_id`, `product_id`) + Nested Loop | 18,486 | **8,213** (-55.6%) | 67.906 ms | **19.332 ms** | **3.5×** |

* **Storage Overhead**: `orders` (`137 MB` heap + `43 MB` indexes = **+31.1%**); `order_items` (`83 MB` heap + `89 MB` indexes = **+107.3%** — indexes exceed table heap).
* **Write Penalty**: Inserting 50,000 orders takes **376.3 ms** unindexed vs **744.4 ms** with PK + Composite B-Tree + GIN (**+97.8% / ~1.98× slower writes**).

Detailed analysis, plan comparisons, buffer statistics, and oral defense answers are in [component_c/PERFORMANCE_REPORT.md](component_c/PERFORMANCE_REPORT.md) and [component_c/SLIDES_COMPONENT_C.md](component_c/SLIDES_COMPONENT_C.md).
