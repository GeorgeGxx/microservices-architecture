import asyncio
import logging
import os
from datetime import datetime, timedelta, timezone
from contextlib import asynccontextmanager
from fastapi import FastAPI
from app.observability import glitchtip as _glitchtip  # initialize before the FastAPI app
from fastapi.middleware.cors import CORSMiddleware
from fastapi.openapi.docs import get_swagger_ui_html
from fastapi.responses import HTMLResponse, RedirectResponse
from app.config import settings
from app.infrastructure.database import engine, Base, AsyncSessionLocal
from app.infrastructure.repositories import SqlAlchemyAnalyticsStateRepository, SqlAlchemyFunnelRepository
from app.infrastructure.metrics import (
    orders_gauge,
    revenue_gauge,
    cohort_orders_gauge,
    cohort_revenue_gauge,
    set_cart_abandonment_metrics,
    set_order_pipeline_metrics,
    sku_sales_gauge,
    funnel_events_counter,
)
from app.infrastructure.kafka_consumer import kafka_consumer
from app.presentation.routers import router
from app.infrastructure.telemetry import setup_telemetry
from prometheus_fastapi_instrumentator import Instrumentator

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] [%(name)s] %(message)s",
)
logger = logging.getLogger("AnalyticsApp")

DOCS_URL = "/docs"
OPENAPI_URL = "/openapi.json"

@asynccontextmanager
async def lifespan(app: FastAPI):
    # 1. Startup: Auto-create tables in PostgreSQL 18
    logger.info("Initializing PostgreSQL 18 schema for analytics-service...")
    for attempt in range(1, 15):
        try:
            async with engine.begin() as conn:
                await conn.run_sync(Base.metadata.create_all)
            logger.info("Database schema synchronized successfully")
            break
        except Exception as e:
            logger.warning(f"Database connection attempt {attempt}/15 failed: {e}. Retrying in 2s...")
            await asyncio.sleep(2)

    # 1.1 Startup: Hydrate live Prometheus metrics from PostgreSQL 18 state
    try:
        async with AsyncSessionLocal() as session:
            state_repo = SqlAlchemyAnalyticsStateRepository(session)
            funnel_repo = SqlAlchemyFunnelRepository(session)
            totals = await state_repo.get_sales_totals()
            cohort = await state_repo.get_cohort_summary()
            pipeline_status_counts = await state_repo.get_pipeline_status_counts()
            funnel_counts = await funnel_repo.count_events_by_type()

            completed = totals.get("completed_orders", 0)

            orders_gauge.labels("COMPLETED").set(completed)
            revenue_gauge.set(round(totals.get("total_revenue_usd", 0.0), 2))

            set_order_pipeline_metrics(pipeline_status_counts)

            now = datetime.now(timezone.utc)
            cutoff = now - timedelta(minutes=settings.cart_abandonment_window_minutes)
            eligible_since = now - timedelta(hours=settings.cart_abandonment_lookback_hours)
            eligible_sessions, abandoned_sessions = await funnel_repo.count_eligible_cart_sessions(eligible_since, cutoff)
            abandonment_rate = set_cart_abandonment_metrics(eligible_sessions, abandoned_sessions)

            # Hydrate Prometheus funnel event counters from PostgreSQL SSOT
            for ev_type, cnt in funnel_counts.items():
                funnel_events_counter.labels(event_type=ev_type.lower(), category="Electronics", step="").inc(cnt)

            cohort_orders_gauge.labels("first_time").set(cohort.first_time_orders)
            cohort_orders_gauge.labels("repeat").set(cohort.repeat_orders)
            cohort_orders_gauge.labels("loyal_vip").set(cohort.loyal_vip_orders)

            cohort_revenue_gauge.labels("first_time").set(round(cohort.first_time_revenue, 2))
            cohort_revenue_gauge.labels("repeat").set(round(cohort.repeat_revenue, 2))
            cohort_revenue_gauge.labels("loyal_vip").set(round(cohort.loyal_vip_revenue, 2))

            sku_sales = await state_repo.get_sku_sales()
            for sku, units in sku_sales.items():
                sku_sales_gauge.labels(str(sku)).set(units)

            logger.info(
                "Hydrated Prometheus metrics: %s orders, $%.2f revenue, %.2f%% abandonment, %s SKUs",
                completed,
                float(totals.get("total_revenue_usd", 0.0)),
                abandonment_rate,
                len(sku_sales),
            )
    except Exception as e:
        logger.warning(f"Metrics hydration notice: {e}")

    # 2. Start Kafka consumer
    await kafka_consumer.start()

    try:
        yield
    finally:
        # 3. Shutdown: Disconnect Kafka and database engine
        logger.info("Shutting down analytics-service...")
        await kafka_consumer.stop()
        await engine.dispose()
        logger.info("Cleanup completed")

app = FastAPI(
    title="Analytics Service API",
    description="Real-time e-commerce analytics, shopping cart abandonment rate and customer loyalty cohort tracking",
    version="1.0.0",
    docs_url=None,
    redoc_url="/redoc",
    openapi_url=OPENAPI_URL,
    lifespan=lifespan,
    contact={
        "name": "Novashop Platform Engineering",
        "email": "dev@novashop.local",
    },
    license_info={
        "name": "MIT License",
        "url": "https://opensource.org/licenses/MIT",
    },
    openapi_tags=[
        {"name": "analytics", "description": "Business analytics, sales overview and customer loyalty cohorts"},
        {"name": "funnel", "description": "E-commerce user interaction funnel tracking"},
        {"name": "health", "description": "Service health probes and Prometheus metrics"},
    ],
)

SWAGGER_DARK_CSS = """
<style>
  html, body { background-color: #0f172a !important; color: #e2e8f0 !important; }
  .swagger-ui { color: #e2e8f0; }
  .swagger-ui .topbar { background-color: #020617; border-bottom: 1px solid #1e293b; }
  .swagger-ui .info .title, .swagger-ui .info h1, .swagger-ui .info h2, .swagger-ui .info h3,
  .swagger-ui .info p, .swagger-ui .info li, .swagger-ui .opblock-tag,
  .swagger-ui .opblock .opblock-summary-operation-id, .swagger-ui .opblock .opblock-summary-path,
  .swagger-ui .opblock .opblock-summary-description, .swagger-ui table thead tr td,
  .swagger-ui table thead tr th, .swagger-ui .parameter__name, .swagger-ui .parameter__type,
  .swagger-ui .response-col_status, .swagger-ui .response-col_description, .swagger-ui label,
  .swagger-ui .model-title, .swagger-ui .model { color: #e2e8f0 !important; }
  .swagger-ui .scheme-container { background-color: #1e293b; box-shadow: none; border-bottom: 1px solid #334155; }
  .swagger-ui .opblock { background-color: #1e293b; border-color: #334155; }
  .swagger-ui .opblock .opblock-section-header { background-color: #0f172a; }
  .swagger-ui .opblock-description-wrapper p, .swagger-ui .opblock-title_normal p { color: #cbd5e1; }
  .swagger-ui input, .swagger-ui textarea, .swagger-ui select { background-color: #0f172a !important; color: #f8fafc !important; border-color: #475569 !important; }
  .swagger-ui .btn { color: #e2e8f0; border-color: #475569; background-color: #1e293b; }
  .swagger-ui .btn.authorize { color: #38bdf8; border-color: #38bdf8; }
  .swagger-ui .btn.execute { background-color: #2563eb; border-color: #2563eb; color: #ffffff; }
  .swagger-ui section.models { border-color: #334155; background-color: #1e293b; }
  .swagger-ui section.models .model-container { background-color: #0f172a; }
  .swagger-ui .dialog-ux .modal-ux { background-color: #1e293b; border-color: #334155; color: #e2e8f0; }
  .swagger-ui .dialog-ux .modal-ux-header h3 { color: #e2e8f0; }
  .swagger-ui .filter .operation-filter-input { background-color: #0f172a; color: #f8fafc; border-color: #475569; }
</style>
"""


@app.get(DOCS_URL, include_in_schema=False)
async def custom_swagger_ui_html():
    html = get_swagger_ui_html(
        openapi_url=app.openapi_url,
        title=f"{app.title} · Swagger UI",
        swagger_ui_parameters={
            "persistAuthorization": True,
            "displayRequestDuration": True,
            "filter": True,
            "tryItOutEnabled": True,
            "deepLinking": True,
            "docExpansion": "list",
            "defaultModelsExpandDepth": 1,
            "showExtensions": True,
            "showCommonExtensions": True,
            "syntaxHighlight": {"theme": "monokai"},
        },
    )
    body = html.body.decode("utf-8").replace("</head>", f"{SWAGGER_DARK_CSS}</head>")
    return HTMLResponse(content=body, status_code=html.status_code)

cors_allowed_origins = [
    origin.strip()
    for origin in os.getenv(
        "CORS_ALLOWED_ORIGINS",
        "http://localhost:5173,http://localhost:8080,https://shop.georgegxx.dev",
    ).split(",")
    if origin.strip()
]

app.add_middleware(
    CORSMiddleware,
    allow_origins=cors_allowed_origins,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

setup_telemetry(app, "analytics-service", settings.environment)
Instrumentator(
    should_group_status_codes=False,
    excluded_handlers=["/health", "/metrics", "/actuator/health", DOCS_URL, OPENAPI_URL],
).instrument(app)

@app.get("/swagger", include_in_schema=False)
@app.get("/swagger-ui", include_in_schema=False)
@app.get("/swagger-ui.html", include_in_schema=False)
async def swagger_ui_redirect():
    """Redirect alternative swagger URLs to the OpenAPI Swagger documentation."""
    return RedirectResponse(url=DOCS_URL)

app.include_router(router)

if __name__ == "__main__":
    import uvicorn
    uvicorn.run("app.main:app", host=settings.server_host, port=settings.server_port, reload=True)
