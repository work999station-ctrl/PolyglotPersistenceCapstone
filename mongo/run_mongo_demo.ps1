# ==============================================================================
# Polyglot Persistence Capstone - Component B MongoDB Demo Runner (PowerShell)
# ==============================================================================
$ErrorActionPreference = "Stop"

$MongoContainer = "advdb-mongo"
$PgContainer = "advdb-postgres"

Write-Host "=== Component B: MongoDB Product Catalog & Reviews ===" -ForegroundColor Cyan

$mongoRunning = docker ps -q -f "name=$MongoContainer"
if (-not $mongoRunning) {
    Write-Error "Container $MongoContainer is not running. Please run: docker compose --profile sql --profile doc up -d"
    exit 1
}

# Copy scripts into container /tmp so mongosh runs in clean non-interactive --file mode
docker cp mongo/01_seed_catalog.js "${MongoContainer}:/tmp/01_seed_catalog.js"
docker cp mongo/02_queries.js "${MongoContainer}:/tmp/02_queries.js"
docker cp mongo/03_polyglot_check.js "${MongoContainer}:/tmp/03_polyglot_check.js"

Write-Host "`n--- Step 1: Seeding 25,000 Products + 20,000 Reviews (45,000 docs) ---" -ForegroundColor Yellow
docker exec $MongoContainer mongosh -u student -p student --authenticationDatabase admin --quiet --file /tmp/01_seed_catalog.js

Write-Host "`n--- Step 2: Running 6 Meaningful Queries & Aggregations ---" -ForegroundColor Yellow
docker exec $MongoContainer mongosh -u student -p student --authenticationDatabase admin --quiet --file /tmp/02_queries.js

$pgRunning = docker ps -q -f "name=$PgContainer"
if ($pgRunning) {
    Write-Host "`n--- Step 3: Cross-Engine Polyglot Check (Product #1 & #1000) ---" -ForegroundColor Yellow
    Write-Host "[PostgreSQL - Transactional Core: Price, Stock, Seller]" -ForegroundColor Green
    docker exec $PgContainer psql -U student -d advdb -c "SELECT p.product_id, p.sku, p.title, p.unit_price, p.stock_qty, s.seller_id, s.store_name FROM products p JOIN sellers s ON s.seller_id = p.seller_id WHERE p.product_id IN (1, 1000) ORDER BY p.product_id;"

    Write-Host "[MongoDB - Rich Catalog: Nested Specs, Variants, Rating Summary]" -ForegroundColor Green
    docker exec $MongoContainer mongosh -u student -p student --authenticationDatabase admin --quiet --file /tmp/03_polyglot_check.js
}

Write-Host "`n=== Component B Demo Complete! ===" -ForegroundColor Cyan
