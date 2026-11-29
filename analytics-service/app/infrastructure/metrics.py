import time
from prometheus_client import Counter, Gauge, generate_latest

funnel_events_counter = Counter(
    "ecommerce_funnel_events_total",
    "Funnel events ingested from ecommerce storefront",
    ["event_type", "category", "step"],
)

cart_abandonment_gauge = Gauge(
    "ecommerce_cart_abandonment_rate",
    "Percentage of eligible storefront cart sessions without a correlated purchase",
)

eligible_cart_sessions_gauge = Gauge(
    "ecommerce_cart_sessions_eligible",
    "Storefront cart sessions older than the configured abandonment window",
)

abandoned_cart_sessions_gauge = Gauge(
    "ecommerce_cart_sessions_abandoned",
    "Eligible storefront cart sessions without a correlated purchase",
)

pipeline_last_success_timestamp = Gauge(
    "ecommerce_orders_pipeline_last_success_timestamp_seconds",
    "Unix timestamp of the last successful order-pipeline refresh from PostgreSQL",
)

cart_abandonment_last_success_timestamp = Gauge(
    "ecommerce_cart_abandonment_last_success_timestamp_seconds",
    "Unix timestamp of the last successful cart-abandonment refresh from PostgreSQL",
)

cohort_orders_gauge = Gauge(
    "ecommerce_orders_by_cohort",
    "Completed orders partitioned by customer loyalty cohort",
    ["cohort"],
)

cohort_revenue_gauge = Gauge(
    "ecommerce_revenue_by_cohort_usd",
    "Delivered revenue partitioned by customer loyalty cohort in USD",
    ["cohort"],
)

orders_gauge = Gauge(
    "ecommerce_orders",
    "Total orders partitioned by lifecycle status",
    ["status"],
)

revenue_gauge = Gauge(
    "ecommerce_revenue_usd",
    "Total net sales revenue from completed orders in USD",
)

active_pipeline_gauge = Gauge(
    "ecommerce_orders_active_in_pipeline",
    "Active orders across 3-stage logistics pipeline matching frontend tracking (PLACED, SHIPPED, DELIVERED)",
    ["status"],
)

sku_sales_gauge = Gauge(
    "ecommerce_sku_sales",
    "Total units sold per product SKU",
    ["sku"],
)

def initialize_metrics() -> None:
    orders_gauge.labels("COMPLETED").set(0)
    orders_gauge.labels("CANCELLED").set(0)
    revenue_gauge.set(0.0)
    cart_abandonment_gauge.set(0.0)
    eligible_cart_sessions_gauge.set(0)
    abandoned_cart_sessions_gauge.set(0)
    cart_abandonment_last_success_timestamp.set(0)
    pipeline_last_success_timestamp.set(0)
    for c in ["first_time", "repeat", "loyal_vip"]:
        cohort_orders_gauge.labels(c).set(0)
        cohort_revenue_gauge.labels(c).set(0.0)
    for s in ["PLACED", "SHIPPED", "DELIVERED"]:
        active_pipeline_gauge.labels(s).set(0)
    for sku in ["000001", "000002", "000003", "000004", "LAPTOP-PRO"]:
        sku_sales_gauge.labels(sku).set(0)

initialize_metrics()

def set_cart_abandonment_metrics(eligible_sessions: int, abandoned_sessions: int) -> float:
    eligible_cart_sessions_gauge.set(eligible_sessions)
    abandoned_cart_sessions_gauge.set(abandoned_sessions)
    rate = round((abandoned_sessions / eligible_sessions) * 100.0, 2) if eligible_sessions else 0.0
    cart_abandonment_gauge.set(rate)
    cart_abandonment_last_success_timestamp.set(time.time())
    return rate

def set_order_pipeline_metrics(status_counts: dict[str, int]) -> None:
    for status in ("PLACED", "SHIPPED", "DELIVERED"):
        active_pipeline_gauge.labels(status).set(status_counts.get(status, 0))
    orders_gauge.labels("CANCELLED").set(status_counts.get("CANCELLED", 0))
    pipeline_last_success_timestamp.set(time.time())

def get_prometheus_metrics() -> bytes:
    return generate_latest()
