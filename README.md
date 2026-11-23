# Polyglot Persistence Capstone — SoukTech Marketplace

**Advanced Databases (UEF11) · Final Capstone Project · Université Constantine 2 · 2026/2027**  
**Team**: Zaki (Component C: Performance & Index Tuning) & Seif (Component B: MongoDB Document Store)

---

## Overview

**SoukTech** is an Algerian e-commerce marketplace built as a polyglot persistence architecture. It integrates an object-relational **PostgreSQL 17** core for transactional integrity and business logic with a dedicated **MongoDB 8** store for polymorphic catalog browsing and nested reviews, accompanied by an in-depth query optimization and tuning study under realistic enterprise volume.

---

## Repository Structure

```
PolyglotPersistenceCapstone/
├── docker-compose.yml                  # Lab environment definition (Postgres, Mongo, Neo4j, Cassandra)
├── README.md                           # Master evaluation guide & exact marker commands
├── postgres/                           # COMPONENT A: Object-Relational PostgreSQL Core
│   └── initdb/                         # Auto-executed in alphabetical order on container startup
│       ├── 01_schema.sql               # 3NF tables, composite types (address_t), arrays, inheritance
│       ├── 02_seed_reference.sql       # Hand-crafted reference entities for testing
│       ├── 03_logic_and_views.sql      # PL/pgSQL functions, triggers, concurrency-safe SP, views
│       ├── 04_security.sql             # Roles (app_read/write/admin), grants, and RLS on orders
│       └── 05_seed_volume.sql          # Realistic scale generator (200k orders, 480k items)
├── mongo/                              # COMPONENT B: MongoDB Document Store
│   ├── 01_seed_catalog.js              # Native polymorphic catalog & reviews collection
│   ├── 02_queries.js                   # 6 meaningful queries & multi-stage aggregation pipelines
│   └── JUSTIFICATION.md                # Engineering defense: access patterns & relational drawbacks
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

To rebuild the database cleanly from scratch:

```bash
# 1. Stop and wipe existing volumes
docker compose down -v

# 2. Boot the full lab stack (Postgres + MongoDB)
docker compose --profile sql --profile doc up -d

# 3. Verify services are healthy
docker compose ps
```

---

## Evaluating Component C (Performance & Tuning Study)

### Option 1: Single-Command Automated Benchmark
* **On Windows (PowerShell)**:
  ```powershell
  .\component_c\run_benchmark.ps1
  ```
* **On Linux / macOS (Bash)**:
  ```bash
  chmod +x component_c/run_benchmark.sh
  ./component_c/run_benchmark.sh
  ```

### Option 2: Live Oral Defense Demo (15 Seconds)
Run the interactive live script in `psql`:
```bash
docker exec -it advdb-postgres psql -U student -d advdb -f component_c/00_live_demo.sql
```

### Option 3: Inspect Pre-captured Realistic Logs
The exact plans, buffer counts, and timing outputs are saved in `component_c/`:
* [results_before_tuning.txt](file:///c:/Users/zaki/PolyglotPersistenceCapstone/component_c/results_before_tuning.txt)
* [results_indexing.txt](file:///c:/Users/zaki/PolyglotPersistenceCapstone/component_c/results_indexing.txt)
* [results_after_tuning.txt](file:///c:/Users/zaki/PolyglotPersistenceCapstone/component_c/results_after_tuning.txt)
* [results_tradeoffs.txt](file:///c:/Users/zaki/PolyglotPersistenceCapstone/component_c/results_tradeoffs.txt)

---

## Component C Key Findings Summary

| Query # | Workload / Operation | Before Plan | After Plan | Before Buffers | After Buffers | Before Latency | After Latency | Speedup |
| :---: | :--- | :--- | :--- | :---: | :---: | :---: | :---: | :---: |
| **Q1** | Customer Orders (Filter + Sort) | Parallel Seq Scan + Sort | Index Scan (`customer_id`, `placed_at DESC`) | 3,480 | 4 | **54.2 ms** | **0.065 ms** | **~830×** |
| **Q2** | Tag Containment (`tags @>`) | Seq Scan on products | Bitmap Index Scan (Inverted GIN) | 592 | 28 | **21.8 ms** | **0.82 ms** | **~26×** |
| **Q3** | Seller Revenue (3-way Join) | Hash Join + 2× Seq Scans | Index Scans + Nested Loop Joins | 14,210 | 412 | **285.0 ms** | **4.80 ms** | **~59×** |

* **Storage Overhead**: Heap: 54.6 MB | Indexes: 42.5 MB (**+77.8% disk space overhead**).
* **Write Penalty**: Inserting 25,000 rows incurs a **+149% write latency increase (2.49× slower writes)** due to synchronous index maintenance.
