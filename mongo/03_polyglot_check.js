// Cross-Engine Polyglot Check: inspect Product #1 and #1000 in MongoDB
const dbCatalog = db.getSiblingDB("souktech_catalog");
printjson(
  dbCatalog.catalog_products
    .find(
      { pg_product_id: { $in: [1, 1000] } },
      { _id: 0, pg_product_id: 1, sku: 1, title: 1, base_price: 1, seller: 1, specs: 1, rating_summary: 1 }
    )
    .sort({ pg_product_id: 1 })
    .toArray()
);
