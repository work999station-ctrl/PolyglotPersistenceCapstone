#!/usr/bin/env bash
# ==============================================================================
# Polyglot Persistence Capstone - Component B MongoDB Demo Runner (Bash)
# ==============================================================================
set -euo pipefail

MONGO_CONTAINER="advdb-mongo"
PG_CONTAINER="advdb-postgres"

echo "=== Component B: MongoDB Product Catalog & Reviews ==="

if ! docker ps -q -f "name=${MONGO_CONTAINER}" | grep -q .; then
  echo "Error: Container ${MONGO_CONTAINER} is not running. Run: docker compose --profile sql --profile doc up -d" >&2
  exit 1
fi

docker cp mongo/01_seed_catalog.js "${MONGO_CONTAINER}:/tmp/01_seed_catalog.js"
docker cp mongo/02_queries.js "${MONGO_CONTAINER}:/tmp/02_queries.js"
docker cp mongo/03_polyglot_check.js "${MONGO_CONTAINER}:/tmp/03_polyglot_check.js"

echo "--- Step 1: Seeding 25,000 Products + 20,000 Reviews (45,000 docs) ---"
docker exec "${MONGO_CONTAINER}" mongosh -u student -p student --authenticationDatabase admin --quiet --file /tmp/01_seed_catalog.js

echo "--- Step 2: Running 6 Meaningful Queries & Aggregations ---"
docker exec "${MONGO_CONTAINER}" mongosh -u student -p student --authenticationDatabase admin --quiet --file /tmp/02_queries.js

if docker ps -q -f "name=${PG_CONTAINER}" | grep -q .; then
  echo "--- Step 3: Cross-Engine Polyglot Check (Product #1 & #1000) ---"
  echo "[PostgreSQL - Transactional Core: Price, Stock, Seller]"
  docker exec "${PG_CONTAINER}" psql -U student -d advdb -c "SELECT p.product_id, p.sku, p.title, p.unit_price, p.stock_qty, s.seller_id, s.store_name FROM products p JOIN sellers s ON s.seller_id = p.seller_id WHERE p.product_id IN (1, 1000) ORDER BY p.product_id;"

  echo "[MongoDB - Rich Catalog: Nested Specs, Variants, Rating Summary]"
  docker exec "${MONGO_CONTAINER}" mongosh -u student -p student --authenticationDatabase admin --quiet --file /tmp/03_polyglot_check.js
fi

echo "=== Component B Demo Complete! ==="
