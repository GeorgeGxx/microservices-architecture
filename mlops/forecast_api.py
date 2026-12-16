"""Serve seven-day SKU demand forecasts from the latest successful MLflow run."""

from __future__ import annotations

import asyncio
import logging
import os
import time
from datetime import date, datetime, timedelta, timezone
from functools import lru_cache
from pathlib import Path
from time import perf_counter
from typing import Annotated, Any

import jwt
import mlflow
import mlflow.sklearn
import pandas as pd
import sentry_sdk
from sentry_sdk.integrations.fastapi import FastApiIntegration
from sentry_sdk.integrations.logging import LoggingIntegration
from fastapi import Depends, FastAPI, HTTPException
from fastapi.openapi.docs import get_swagger_ui_html
from fastapi.responses import HTMLResponse
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from mlflow import MlflowClient
from model_invariants import clamp_predictions
from prometheus_client import (
    CONTENT_TYPE_LATEST,
    REGISTRY,
    Counter,
    Gauge,
    Histogram,
    generate_latest,
)
from sklearn.ensemble import RandomForestRegressor
from starlette.responses import Response

from opentelemetry import trace
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import BatchSpanProcessor
from opentelemetry.exporter.otlp.proto.http.trace_exporter import OTLPSpanExporter
from opentelemetry.sdk.resources import Resource
from opentelemetry.semconv.resource import ResourceAttributes
from opentelemetry.propagate import set_global_textmap
from opentelemetry.trace.propagation.tracecontext import TraceContextTextMapPropagator
from opentelemetry.instrumentation.fastapi import FastAPIInstrumentor
from opentelemetry.instrumentation.logging import LoggingInstrumentor

logger = logging.getLogger("DemandForecastApi")


def _sanitize_sentry_event(event: dict, _hint: dict) -> dict:
    event.pop("request", None)
    event.pop("user", None)
    event.pop("contexts", None)
    event.pop("extra", None)
    event.pop("breadcrumbs", None)
    event.pop("message", None)
    event.pop("transaction", None)
    event["tags"] = {
        "service": "demand-forecast-service",
        "environment": os.getenv("ENVIRONMENT", "development"),
    }
    for exception in event.get("exception", {}).get("values", []):
        exception["value"] = "[redacted]"
        exception.pop("mechanism", None)
    return event


sentry_sdk.init(
    dsn=os.getenv("SENTRY_DSN") or None,
    environment=os.getenv("ENVIRONMENT", "development"),
    release=os.getenv("APP_RELEASE", "unknown"),
    send_default_pii=False,
    max_breadcrumbs=0,
    traces_sample_rate=0.0,
    integrations=[
        FastApiIntegration(),
        LoggingIntegration(level=None, event_level=None),
    ],
    ignore_errors=[asyncio.CancelledError],
    before_send=_sanitize_sentry_event,
    before_breadcrumb=lambda _breadcrumb, _hint: None,
)


class CorrelatedLogFormatter(logging.Formatter):
    """Formats log records with ISO-8601 timestamp and [service,traceId,spanId] for Alloy/Loki correlation."""

    def format(self, record: logging.LogRecord) -> str:
        span = trace.get_current_span()
        span_ctx = span.get_span_context() if span else None

        if span_ctx and span_ctx.is_valid:
            trace_id = format(span_ctx.trace_id, "032x")
            span_id = format(span_ctx.span_id, "016x")
        else:
            trace_id = getattr(record, "otelTraceID", "") or ""
            span_id = getattr(record, "otelSpanID", "") or ""

        record.trace_correlation = f"[demand-forecast-service,{trace_id},{span_id}]"
        return super().format(record)


def setup_telemetry(app: FastAPI) -> TracerProvider:
    otel_endpoint = os.getenv("OTEL_EXPORTER_OTLP_ENDPOINT", "http://localhost:4318")
    trace_url = otel_endpoint if otel_endpoint.endswith("/v1/traces") else f"{otel_endpoint.rstrip('/')}/v1/traces"

    resource = Resource.create({
        ResourceAttributes.SERVICE_NAME: "demand-forecast-service",
        ResourceAttributes.SERVICE_VERSION: "1.0.0",
        ResourceAttributes.DEPLOYMENT_ENVIRONMENT: os.getenv("ENVIRONMENT", "dev"),
    })

    provider = TracerProvider(resource=resource)
    try:
        exporter = OTLPSpanExporter(endpoint=trace_url)
        provider.add_span_processor(BatchSpanProcessor(exporter))
    except Exception as e:
        logger.warning("Could not initialize OTLP trace exporter at %s: %s", trace_url, e)

    trace.set_tracer_provider(provider)
    set_global_textmap(TraceContextTextMapPropagator())

    LoggingInstrumentor().instrument(set_logging_format=False)
    handler = logging.StreamHandler()
    handler.setFormatter(CorrelatedLogFormatter(
        "%(asctime)s %(levelname)5s %(trace_correlation)s [%(name)s] : %(message)s",
        datefmt="%Y-%m-%dT%H:%M:%S",
    ))
    root = logging.getLogger()
    root.handlers.clear()
    root.addHandler(handler)
    root.setLevel(logging.INFO)

    FastAPIInstrumentor.instrument_app(app, tracer_provider=provider)
    logger.info("OpenTelemetry initialized for demand-forecast-service -> %s", trace_url)
    return provider


class ModelUnavailableError(RuntimeError):
    """Raised when no usable model or historical sales data is available."""

    def __init__(self, detail: str) -> None:
        super().__init__(detail)
        self.detail = detail
        self.status_code = 503


class SalesDataInvalidError(ValueError):
    """Raised when sales input data fails structure or content validation."""

    def __init__(self, detail: str) -> None:
        super().__init__(detail)
        self.detail = detail
        self.status_code = 422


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

app = FastAPI(
    title="Demand Forecast API",
    description="MLOps Demand Forecasting & Sales Capture API",
    version="1.0.0",
    docs_url=None,
)


@app.get("/docs", include_in_schema=False)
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
setup_telemetry(app)
bearer = HTTPBearer(auto_error=False)
EXPERIMENT_NAME = os.getenv("MLFLOW_EXPERIMENT_NAME", "inventory-demand-forecast")
TRACKING_URI = os.getenv("MLFLOW_TRACKING_URI", "http://mlflow:5000")
SALES_DATA_PATH = Path(os.getenv("MLOPS_SALES_PATH", "/data/synthetic_sales.csv"))
HORIZON_DAYS = 7
REQUESTS = Counter(
    "demand_forecast_http_requests_total",
    "HTTP requests handled by the demand forecast API.",
    ["method", "path", "status"],
)
REQUEST_DURATION = Histogram(
    "demand_forecast_http_request_duration_seconds",
    "Demand forecast API request duration in seconds.",
    ["method", "path"],
)
LAST_SUCCESS = Gauge(
    "demand_forecast_last_success_unixtime",
    "Unix timestamp of the last successful forecast response.",
)
LAST_OBSERVED_SALE = Gauge(
    "demand_forecast_last_observed_sale_unixtime",
    "Unix timestamp of the latest date in the sales input file.",
)
MODEL_RMSE = Gauge(
    "demand_forecast_model_rmse",
    "Root Mean Squared Error of the active demand forecast model.",
)
MODEL_MAE = Gauge(
    "demand_forecast_model_mae",
    "Mean Absolute Error of the active demand forecast model.",
)
MODEL_AGE_SECONDS = Gauge(
    "demand_forecast_model_age_seconds",
    "Age of the active demand forecast model in seconds since training.",
)
MODEL_AVAILABLE = Gauge(
    "demand_forecast_model_available",
    "Whether the API has loaded a usable demand forecast model from MLflow (1=yes, 0=no).",
)
MODEL_CHECKED = Gauge(
    "demand_forecast_model_check_performed",
    "Whether this API process has attempted to load a model from MLflow (1=yes, 0=no).",
)
MODEL_AVAILABLE.set(0)
MODEL_CHECKED.set(0)


@app.get("/metrics")
@app.get("/metrics/")
def metrics() -> Response:
    return Response(content=generate_latest(REGISTRY), media_type=CONTENT_TYPE_LATEST)


@lru_cache(maxsize=2)
def jwks_client(uri: str) -> jwt.PyJWKClient:
    return jwt.PyJWKClient(uri)


@app.middleware("http")
async def record_http_metrics(request, call_next):
    started_at = perf_counter()
    response = await call_next(request)
    path = request.url.path
    if not path.startswith("/metrics"):
        REQUESTS.labels(request.method, path, str(response.status_code)).inc()
        REQUEST_DURATION.labels(request.method, path).observe(perf_counter() - started_at)
    return response


@lru_cache(maxsize=4)
def _load_model(model_uri: str) -> RandomForestRegressor:
    """Keep artifacts warm, while allowing a newly logged model to replace them."""
    return mlflow.sklearn.load_model(model_uri)


def require_admin(
    credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(bearer)] = None,
) -> dict[str, Any]:
    """Validate the Keycloak access token and require the ADMIN realm role."""
    if credentials is None or credentials.scheme.lower() != "bearer":
        raise HTTPException(status_code=401, detail="Bearer token required")

    issuer = os.getenv(
        "KEYCLOAK_ISSUER", "http://localhost:8181/realms/microservices-realm"
    )
    jwks_uri = os.getenv(
        "KEYCLOAK_JWKS_URI",
        "http://keycloak:8181/realms/microservices-realm/protocol/openid-connect/certs",
    )
    allowed_issuers = {
        issuer.rstrip("/"),
        "http://localhost:8181/realms/microservices-realm",
        "http://127.0.0.1:8181/realms/microservices-realm",
        "http://keycloak.auth.svc.cluster.local/realms/microservices-realm",
        "http://keycloak.auth.svc.cluster.local:8181/realms/microservices-realm",
    }
    try:
        signing_key = jwks_client(jwks_uri).get_signing_key_from_jwt(credentials.credentials)
        claims = jwt.decode(
            credentials.credentials,
            signing_key.key,
            algorithms=["RS256"],
            options={"verify_aud": False},
        )
        token_issuer = str(claims.get("iss", "")).rstrip("/")
        if token_issuer not in allowed_issuers and not token_issuer.endswith("/realms/microservices-realm"):
            raise HTTPException(status_code=401, detail="Invalid token issuer")
    except (jwt.PyJWTError, jwt.PyJWKClientError) as exc:
        raise HTTPException(status_code=401, detail="Invalid or expired access token") from exc

    roles = claims.get("realm_access", {}).get("roles", [])
    if "ADMIN" not in roles and "admin" not in roles:
        raise HTTPException(status_code=403, detail="ADMIN role required")
    return claims


_ACTIVE_MODEL_ENTRY: tuple[RandomForestRegressor, str, datetime, float] | None = None
MODEL_CACHE_TTL_SEC = float(os.getenv("MLOPS_MODEL_CACHE_TTL_SEC", "5.0"))


def _resolve_active_sales_path() -> Path:
    if SALES_DATA_PATH.name == "synthetic_sales.csv":
        parquet_candidate = SALES_DATA_PATH.with_name("sales_parquet")
        if parquet_candidate.is_dir():
            partitions = [
                child
                for child in parquet_candidate.iterdir()
                if child.is_dir() and child.name.startswith("date=")
            ]
            if len(partitions) >= 8:
                return parquet_candidate
    return SALES_DATA_PATH


def _infer_preferred_input_format(path: Path) -> str:
    if path.is_dir() or path.suffix.lower() == ".parquet":
        return "parquet"
    return "csv"


def _is_usable_logged_model(logged_model: Any) -> bool:
    return bool(
        logged_model.name == "demand-forecast"
        and logged_model.status.name == "READY"
        and logged_model.source_run_id
    )


def _run_matches_format(run: Any, preferred_input_format: str | None) -> bool:
    if not preferred_input_format:
        return True
    params = getattr(run.data, "params", None)
    if not isinstance(params, dict) or "input_format" not in params:
        return True
    return params["input_format"] == preferred_input_format


def _select_champion_or_best_model(
    client: MlflowClient, experiment_id: str, preferred_input_format: str | None = None
) -> tuple[Any, Any] | None:
    logged_models = client.search_logged_models(
        experiment_ids=[experiment_id],
        order_by=[{"field_name": "creation_time", "ascending": False}],
        max_results=100,
    )
    valid_models: list[tuple[Any, Any]] = []
    preferred_models: list[tuple[Any, Any]] = []
    fallback_champions: list[tuple[Any, Any]] = []
    for logged_model in logged_models:
        if not _is_usable_logged_model(logged_model):
            continue
        run = client.get_run(logged_model.source_run_id)
        if run.info.status != "FINISHED":
            continue
        valid_models.append((logged_model, run))
        matches = _run_matches_format(run, preferred_input_format)
        is_champion = run.data.tags.get("model_role") == "champion"
        if is_champion and matches:
            return logged_model, run
        if matches:
            preferred_models.append((logged_model, run))
        elif is_champion:
            fallback_champions.append((logged_model, run))
    return (preferred_models or fallback_champions or valid_models or [None])[0]


def _fallback_or_fail_model(detail: str, cause: Exception | None = None) -> tuple[RandomForestRegressor, str, datetime]:
    if _ACTIVE_MODEL_ENTRY is not None:
        return _ACTIVE_MODEL_ENTRY[0], _ACTIVE_MODEL_ENTRY[1], _ACTIVE_MODEL_ENTRY[2]
    MODEL_AVAILABLE.set(0)
    if cause is not None:
        raise ModelUnavailableError(detail) from cause
    raise ModelUnavailableError(detail)


def _update_model_metrics(chosen_run: Any, created: datetime) -> None:
    run_metrics = chosen_run.data.metrics or {}
    rmse_val = run_metrics.get("rmse")
    mae_val = run_metrics.get("mae")
    if rmse_val is not None:
        MODEL_RMSE.set(rmse_val)
    if mae_val is not None:
        MODEL_MAE.set(mae_val)
    MODEL_AGE_SECONDS.set(max(0.0, (datetime.now(timezone.utc) - created).total_seconds()))


def load_latest_model() -> tuple[RandomForestRegressor, str, datetime]:
    global _ACTIVE_MODEL_ENTRY
    MODEL_CHECKED.set(1)
    now_mono = perf_counter()

    if _ACTIVE_MODEL_ENTRY is not None and (now_mono - _ACTIVE_MODEL_ENTRY[3] < MODEL_CACHE_TTL_SEC):
        cached_model, cached_run_id, cached_created, _ = _ACTIVE_MODEL_ENTRY
        MODEL_AGE_SECONDS.set(max(0.0, (datetime.now(timezone.utc) - cached_created).total_seconds()))
        return cached_model, cached_run_id, cached_created

    try:
        mlflow.set_tracking_uri(TRACKING_URI)
        client = MlflowClient(tracking_uri=TRACKING_URI)
        experiment = client.get_experiment_by_name(EXPERIMENT_NAME)
        if experiment is None:
            return _fallback_or_fail_model("No trained demand model is available yet")

        active_path = _resolve_active_sales_path()
        preferred_format = _infer_preferred_input_format(active_path)
        selected = _select_champion_or_best_model(client, experiment.experiment_id, preferred_format)
        if not selected:
            return _fallback_or_fail_model("No successfully completed demand model is available")

        chosen_logged_model, chosen_run = selected
        model = _load_model(chosen_logged_model.model_uri)
        created = datetime.fromtimestamp(
            chosen_logged_model.creation_timestamp / 1000, tz=timezone.utc
        )
        _update_model_metrics(chosen_run, created)

        _ACTIVE_MODEL_ENTRY = (model, chosen_run.info.run_id, created, now_mono)
        MODEL_AVAILABLE.set(1)
        return model, chosen_run.info.run_id, created

    except Exception as exc:
        if isinstance(exc, (ModelUnavailableError, SalesDataInvalidError)):
            raise
        return _fallback_or_fail_model("Could not load the latest trained model", exc)


_DAILY_HISTORY_CACHE: tuple[pd.DataFrame, str, date, date, float, float] | None = None
HISTORY_CACHE_TTL_SEC = float(os.getenv("MLOPS_HISTORY_CACHE_TTL_SEC", "5.0"))


def _get_path_mtime(path: Path) -> float:
    try:
        latest = path.stat().st_mtime
        if path.is_dir():
            for child in path.rglob("*"):
                if not child.name.startswith(("_", ".")):
                    latest = max(latest, child.stat().st_mtime)
        return latest
    except OSError:
        return 0.0


def _read_sales_file(path: Path) -> pd.DataFrame:
    try:
        if path.is_dir() or path.suffix.lower() == ".parquet":
            return pd.read_parquet(path)
        return pd.read_csv(path)
    except (OSError, ValueError, ImportError) as exc:
        raise ModelUnavailableError("Could not read the sales data") from exc


def _clean_and_aggregate_sales(sales: pd.DataFrame, file_stem: str) -> tuple[pd.DataFrame, str]:
    required = {"date", "product_id", "units_sold"}
    if not required.issubset(sales.columns):
        raise SalesDataInvalidError("Sales data requires date, product_id, and units_sold columns")
    sales["date"] = pd.to_datetime(sales["date"], errors="coerce").dt.date
    sales["units_sold"] = pd.to_numeric(sales["units_sold"], errors="coerce")
    sales = sales.dropna(subset=["date", "product_id", "units_sold"])
    sales = sales[sales["units_sold"] >= 0]
    if "order_number" in sales.columns:
        if "kafka_timestamp" in sales.columns:
            sales = sales.sort_values("kafka_timestamp")
        sales = sales.drop_duplicates(subset=["order_number", "product_id"], keep="last")
    if sales.empty:
        raise SalesDataInvalidError("Sales data has no usable dated rows")

    # Bound historical depth to the most recent 90 days for inference efficiency
    max_history_date = sales["date"].max()
    min_cutoff = max_history_date - timedelta(days=90)
    sales = sales[sales["date"] >= min_cutoff]

    aggregated = (
        sales.groupby(["date", "product_id"], as_index=False)["units_sold"]
        .sum()
        .rename(columns={"product_id": "sku"})
    )
    source = "captured-sales"
    if "synthetic" in file_stem.lower() or (
        "order_number" in sales.columns and sales["order_number"].astype(str).str.startswith("SYNTH-").all()
    ):
        source = "synthetic"

    return aggregated, source


def _daily_history() -> tuple[pd.DataFrame, str, date, date]:
    global _DAILY_HISTORY_CACHE
    active_sales_path = _resolve_active_sales_path()
    if not active_sales_path.exists():
        raise ModelUnavailableError(f"Sales data is missing: {active_sales_path.name}")

    now_mono = perf_counter()
    current_mtime = _get_path_mtime(active_sales_path)
    if _DAILY_HISTORY_CACHE is not None:
        cached_df, cached_source, cached_min, cached_max, cached_at, cached_mtime = _DAILY_HISTORY_CACHE
        if now_mono - cached_at < HISTORY_CACHE_TTL_SEC and cached_mtime == current_mtime:
            return cached_df, cached_source, cached_min, cached_max

    sales = _read_sales_file(active_sales_path)
    aggregated, source = _clean_and_aggregate_sales(sales, active_sales_path.stem)

    min_date = min(aggregated["date"])
    max_date = max(aggregated["date"])
    _DAILY_HISTORY_CACHE = (aggregated, source, min_date, max_date, now_mono, current_mtime)
    return aggregated, source, min_date, max_date


def _forecast_product(
    model: RandomForestRegressor, history: pd.DataFrame, sku: str
) -> dict[str, Any]:
    product = history[history["sku"] == sku].sort_values("date")
    days_available = (product["date"].max() - product["date"].min()).days + 1
    if days_available < 8:
        return {
            "sku": sku,
            "status": "INSUFFICIENT_HISTORY",
            "historyDays": days_available,
            "forecasts": [],
            "totalUnits": None,
        }

    daily = product.set_index("date")["units_sold"].astype(float)
    daily = daily.reindex(pd.date_range(product["date"].min(), product["date"].max(), freq="D").date, fill_value=0.0)
    observed_dates = list(daily.index)
    observed_values = daily.to_numpy(dtype=float).tolist()
    predictions: list[dict[str, Any]] = []

    for _ in range(1, HORIZON_DAYS + 1):
        prediction_date = observed_dates[-1] + timedelta(days=1)
        # pyspark.sql.functions.dayofweek numbers Sunday=1 through Saturday=7.
        spark_day_of_week = ((prediction_date.weekday() + 1) % 7) + 1
        features = pd.DataFrame(
            [{
                "lag_1": observed_values[-1],
                "lag_7": observed_values[-7],
                "day_of_week": spark_day_of_week,
                "day_of_year": prediction_date.timetuple().tm_yday,
            }]
        )
        units = float(clamp_predictions(model.predict(features))[0])
        predictions.append({"date": prediction_date.isoformat(), "units": round(units, 1)})
        observed_dates.append(prediction_date)
        observed_values.append(units)

    return {
        "sku": sku,
        "status": "READY",
        "historyDays": days_available,
        "forecasts": predictions,
        "totalUnits": round(sum(item["units"] for item in predictions), 1),
    }


@app.get("/health")
def health() -> dict[str, str]:
    try:
        load_latest_model()
        _, _, _, last_date = _daily_history()
        LAST_OBSERVED_SALE.set(
            datetime.combine(last_date, datetime.min.time(), tzinfo=timezone.utc).timestamp()
        )
    except Exception as exc:
        logger.debug("Health probe telemetry refresh skipped: %s", exc)
    return {"status": "UP"}


@app.get("/info")
def info() -> dict[str, Any]:
    return {
        "service": "demand-forecast-service",
        "version": "1.0.0",
        "git_commit": os.getenv("GIT_COMMIT", "dev"),
        "environment": os.getenv("ENVIRONMENT", "dev"),
        "tracking_uri": TRACKING_URI,
        "experiment_name": EXPERIMENT_NAME,
    }


@app.get(
    "/api/forecast",
    responses={
        401: {"description": "Unauthorized - Missing or invalid Bearer token"},
        403: {"description": "Forbidden - ADMIN role required"},
        422: {"description": "Unprocessable Entity - Invalid sales data"},
        503: {"description": "Service Unavailable - Model or sales data unavailable"},
    },
)
def get_forecast(_: Annotated[dict[str, Any], Depends(require_admin)]) -> dict[str, Any]:
    """Return daily SKU predictions for seven days after the last observed date."""
    try:
        model, run_id, model_created_at = load_latest_model()
        history, source, first_date, last_date = _daily_history()
        LAST_SUCCESS.set(time.time())
        LAST_OBSERVED_SALE.set(
            datetime.combine(last_date, datetime.min.time(), tzinfo=timezone.utc).timestamp()
        )
        products = [
            _forecast_product(model, history, str(sku))
            for sku in sorted(history["sku"].unique())
        ]
        return {
            "horizonDays": HORIZON_DAYS,
            "dataSource": source,
            "generatedAt": datetime.now(timezone.utc).isoformat(),
            "modelRunId": run_id,
            "modelCreatedAt": model_created_at.isoformat(),
            "historyStartDate": first_date.isoformat(),
            "historyEndDate": last_date.isoformat(),
            "products": products,
        }
    except ModelUnavailableError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc
    except SalesDataInvalidError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc
