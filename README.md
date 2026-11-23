# Polyglot Persistence Capstone — SoukTech Marketplace

**Advanced Databases (UEF11) · Final Capstone Project · Université Constantine 2 · 2026/2027**  
**Team**: Zaki (Component C: Performance & Index Tuning) & Seif (Component B: MongoDB Document Store)

---

## Overview

**SoukTech** is an Algerian e-commerce marketplace built as a **polyglot persistence** architecture on the standard course Docker lab:

- **Component A — PostgreSQL 17 (Object-Relational Core):** Authoritative transactional backbone holding normalized 3NF tables, composite types (`address_t`, `contact_info_t`), arrays (`tags`, `flags`), table inheritance (`audit_event` → `order_audit_event` / `stock_audit_event`), PL/pgSQL functions, audit triggers, a concurrency-safe checkout procedure (`sp_place_order` using `SELECT ... FOR UPDATE`), views & materialized views, and least-privilege roles with Row-Level Security (RLS).
- **Component B — MongoDB 8 (Native Document Store):** Handles the polymorphic product catalog (`catalog_products`: 25,000 documents linked 1-to-1 with PostgreSQL via `pg_product_id`, `sku`, and `pg_seller_id`) with nested category-specific `specs` and embedded `variants`, plus `product_reviews` (20,000 customer review documents, total 45,000 docs).
- **Component C — PostgreSQL Performance & Tuning Study:** Benchmarks 3 representative queries with `EXPLAIN (ANALYZE, BUFFERS)` before and after B-tree & GIN indexes on 200,000 orders and ~480,000 order items, plus live write/storage trade-off measurements, a 15-second oral defense live demo, and a 9-slide presentation deck.

---

## Repository Structure

```text
PolyglotPersistenceCapstone/
├── docker-compose.yml                  # Standard course lab (Postgres 17, Mongo 8, Neo4j 5, Cassandra 5)
├── README.md                           # Master evaluation guide & exact marker commands
├── postgres/                           # COMPONENT A: Object-Relational PostgreSQL Core
│   └── initdb/                         # Auto-executed in alphabetical order on fresh Postgres startup
│       ├── 01_schema.sql               # 3NF tables, composite types, arrays, inheritance
│       ├── 02_seed_reference.sql       # Hand-crafted reference rows (15 SKUs, 5 sellers, etc.)
│       ├── 03_logic_and_views.sql      # PL/pgSQL functions, triggers, sp_place_order, views
│       ├── 04_security.sql             # Roles (app_read/write/admin), GRANT/REVOKE, RLS
│       └── 05_seed_volume.sql          # Volume generator (25k products, 200k orders, ~480k items)
├── mongo/                              # COMPONENT B: Native MongoDB Catalog & Reviews
│   ├── 01_seed_catalog.js              # Seeds 25k catalog_products + 20k product_reviews & native indexes
│   ├── 02_queries.js                   # 6 meaningful queries (nested, $elemMatch, $all, $group, $unwind, $lookup)
│   ├── 03_polyglot_check.js            # Cross-engine consistency inspection helper (Product #1 & #1000)
│   ├── run_mongo_demo.ps1              # Windows PowerShell automated Component B + cross-engine demo runner
│   ├── run_mongo_demo.sh               # Linux/macOS automated Component B + cross-engine demo runner
│   └── JUSTIFICATION.md                # Written justification (access pattern, why MongoDB, Postgres trade-offs)
└── component_c/                        # COMPONENT C: Performance & Index Tuning Study
    ├── 00_live_demo.sql                # 15-second all-in-one live oral defense demo script
    ├── 01_explain_before_tuning.sql    # Capture EXPLAIN (ANALYZE, BUFFERS) before indexing
    ├── 02_apply_indexes.sql            # Add targeted B-Tree & Inverted GIN indexes
    ├── 03_explain_after_tuning.sql     # Capture EXPLAIN (ANALYZE, BUFFERS) after indexing
    ├── 04_tradeoff_benchmarks.sql      # Quantitative storage & write amplification benchmarks
    ├── 05_citus_bonus.sql              # Optional extra credit: Distributed table study with Citus
    ├── results_before_tuning.txt       # Captured baseline EXPLAIN (ANALYZE, BUFFERS) logs
    ├── results_indexing.txt            # Captured index build timings and catalog statistics logs
    ├── results_after_tuning.txt        # Captured tuned EXPLAIN (ANALYZE, BUFFERS) logs
    ├── results_tradeoffs.txt           # Captured heap vs index sizes and write penalty logs
    ├── run_benchmark.sh                # Linux/macOS automated benchmark runner
    ├── run_benchmark.ps1               # Windows PowerShell automated benchmark runner
    ├── PERFORMANCE_REPORT.md           # Comprehensive study report with plans, timings & defense Q&A
    └── SLIDES_COMPONENT_C.md           # 9-slide presentation deck for oral defense
```

---

## Quickstart & Clean Rebuild (For Markers)

> **Important:** Because `docker-compose.yml` uses Compose profiles (`sql`, `doc`), include `--profile sql --profile doc` in `down -v` so both containers and their data volumes are cleanly wiped before rebuilding.

```bash
# 1. Stop and wipe existing PostgreSQL & MongoDB volumes
docker compose --profile sql --profile doc down -v

# 2. Boot PostgreSQL 17 (auto-runs postgres/initdb/01..05) and MongoDB 8
docker compose --profile sql --profile doc up -d

# 3. Wait until advdb-postgres reports (healthy)
docker compose ps
```

---

## Running Component B (MongoDB Catalog & Reviews)

### Automated Runner (Seeds 45,000 docs, runs 6 queries, and verifies cross-engine sync with PostgreSQL):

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

### Option 2: Live Oral Defense Demo (15 Seconds)

Run the interactive live script in `psql`:
```bash
docker exec -it advdb-postgres psql -U student -d advdb -f component_c/00_live_demo.sql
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
4. **Measure Trade-Offs (Write Amplification & Disk Storage Footprint):**
   ```bash
   docker exec -i advdb-postgres psql -U student -d advdb < component_c/04_tradeoff_benchmarks.sql
   ```

Detailed analysis, plan comparisons, buffer statistics, and oral defense answers are in [component_c/PERFORMANCE_REPORT.md](component_c/PERFORMANCE_REPORT.md).

---

## Component C Key Findings Summary

| Query # | Workload / Operation | Before Plan | After Plan | Before Buffers | After Buffers | Before Latency | After Latency | Speedup |
| :---: | :--- | :--- | :--- | :---: | :---: | :---: | :---: | :---: |
| **Q1** | Customer Orders (`customer_id`, date range) | Parallel Seq Scan (4,447 buffers) | Bitmap Index Scan (`idx_orders_customer_placed`) | **14.44 ms** | **0.137 ms** | **~105×** |
| **Q2** | Tag Containment (`tags @>`) | Seq Scan across 25,000 rows | Bitmap Index Scan (`idx_products_tags_gin`) | **7.84 ms** | **0.780 ms** | **~10×** |
| **Q3** | Seller Revenue (3-way Join over 480k rows) | Hash Joins + Multi-table Full Scans | Nested Loops + Bitmap Scans | **41.61 ms** | **5.334 ms** | **~8×** |

* **Storage Overhead**: Heap: 66.8 MB | Indexes: 50.8 MB (**+76.0% disk space overhead** on `orders` and `order_items`).
* **Write Penalty**: Inserting 25,000 rows incurs an **+85.1% write latency increase (1.85× slower writes)** due to synchronous index maintenance.
