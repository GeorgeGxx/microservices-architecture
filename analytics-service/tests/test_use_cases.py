import pytest
from typing import Dict, Any
from datetime import datetime, timedelta, timezone
from app.domain.models import EventType, FunnelEvent, CustomerCohortSummary
from app.domain.repositories import FunnelRepository, AnalyticsStateRepository
from app.application.dtos import RecordFunnelEventDto
from app.application.use_cases import (
    RecordFunnelEventUseCase,
    GetFunnelAnalysisUseCase,
    GetCustomerCohortsUseCase,
    GetSalesOverviewUseCase,
)

class InMemoryFunnelRepository(FunnelRepository):
    def __init__(self):
        self.events = []

    async def save_event(self, event: FunnelEvent) -> FunnelEvent:
        self.events.append(event)
        return event

    async def count_events_by_type(self) -> Dict[str, int]:
        counts = {}
        for e in self.events:
            val = e.event_type.value if hasattr(e.event_type, "value") else str(e.event_type)
            counts[val] = counts.get(val, 0) + 1
        return counts

    async def count_eligible_cart_sessions(self, eligible_since: datetime, cutoff: datetime) -> tuple[int, int]:
        latest_cart_by_session = {}
        for event in self.events:
            if (
                event.event_type == EventType.CART_ADD
                and event.session_id
                and event.metadata.get("source") == "storefront"
            ):
                latest_cart_by_session[event.session_id] = max(
                    latest_cart_by_session.get(event.session_id, event.created_at),
                    event.created_at,
                )
        eligible = {
            session_id: created_at
            for session_id, created_at in latest_cart_by_session.items()
            if eligible_since <= created_at <= cutoff
        }
        purchased_sessions = {
            event.session_id
            for event in self.events
            if (
                event.event_type == EventType.PURCHASE_COMPLETED
                and event.session_id
                and event.metadata.get("source") == "storefront"
            )
        }
        abandoned = sum(session_id not in purchased_sessions for session_id in eligible)
        return len(eligible), abandoned

class InMemoryAnalyticsStateRepository(AnalyticsStateRepository):
    def __init__(self):
        self.sales = []
        self.pipeline_statuses = {}

    async def record_pipeline_status(self, order_number: str, status: str) -> None:
        current_status = self.pipeline_statuses.get(order_number)
        rank = {"PLACED": 1, "SHIPPED": 2, "DELIVERED": 3, "CANCELLED": 4}
        if current_status is None or rank.get(status, 0) > rank.get(current_status, 0):
            self.pipeline_statuses[order_number] = status

    async def get_pipeline_status_counts(self) -> Dict[str, int]:
        counts = {}
        for status in self.pipeline_statuses.values():
            counts[status] = counts.get(status, 0) + 1
        return counts

    async def record_completed_order(self, order_number: str, amount: float, user_id: str, items_count: int) -> None:
        self.sales.append({
            "order_number": order_number,
            "amount": amount,
            "user_id": user_id,
            "items_count": items_count,
        })

    async def get_cohort_summary(self) -> CustomerCohortSummary:
        return CustomerCohortSummary(
            first_time_orders=5,
            first_time_revenue=250.0,
            repeat_orders=8,
            repeat_revenue=720.0,
            loyal_vip_orders=15,
            loyal_vip_revenue=2100.0,
        )

    async def get_sales_totals(self) -> Dict[str, Any]:
        return {
            "completed_orders": len(self.sales),
            "total_revenue_usd": sum(s["amount"] for s in self.sales),
            "total_items_sold": sum(s["items_count"] for s in self.sales),
            "basket_sizes": {"single_item": 2, "2_3_items": 3, "bulk_4_plus": 1},
        }

    async def record_sku_sales(self, sku: str, quantity: int) -> None:
        pass

    async def get_sku_sales(self) -> Dict[str, int]:
        return {"000001": 5, "LAPTOP-PRO": 10}

@pytest.mark.asyncio
async def test_record_funnel_event_use_case():
    repo = InMemoryFunnelRepository()
    use_case = RecordFunnelEventUseCase(repo)

    dto = RecordFunnelEventDto(
        event_type="CART_ADD",
        category="Computers",
        step="SHIPPING",
        session_id="sess-001",
    )
    result = await use_case.execute(dto)

    assert result.event_type == "CART_ADD"
    assert result.category == "Computers"
    assert len(repo.events) == 1

@pytest.mark.asyncio
async def test_get_funnel_analysis_use_case():
    funnel_repo = InMemoryFunnelRepository()
    state_repo = InMemoryAnalyticsStateRepository()

    # Ingest 50 session-correlated carts older than the 30-minute eligibility window.
    cart_created_at = datetime.now(timezone.utc) - timedelta(minutes=31)
    for index in range(50):
        await funnel_repo.save_event(FunnelEvent(
            event_type="CART_ADD",
            session_id=f"session-{index}",
            metadata={"source": "storefront"},
            created_at=cart_created_at,
        ))
    for _ in range(20):
        await funnel_repo.save_event(FunnelEvent(event_type="CHECKOUT_START"))

    # Ingest 10 completed orders
    for i in range(10):
        await state_repo.record_completed_order(f"ORD-{i}", 100.0, f"user-{i}", 2)
        await funnel_repo.save_event(FunnelEvent(
            event_type="PURCHASE_COMPLETED",
            session_id=f"session-{i}",
            metadata={"source": "storefront"},
        ))

    use_case = GetFunnelAnalysisUseCase(funnel_repo, state_repo)
    analysis = await use_case.execute()

    assert analysis.cart_add_count == 50
    assert analysis.checkout_start_count == 20
    assert analysis.completed_purchases == 10
    assert analysis.eligible_cart_sessions == 50
    assert analysis.abandoned_cart_sessions == 40
    assert analysis.cart_abandonment_rate_pct == 80.0

@pytest.mark.asyncio
async def test_get_customer_cohorts_and_sales_overview():
    state_repo = InMemoryAnalyticsStateRepository()
    await state_repo.record_completed_order("ORD-01", 50.0, "user-1", 1)

    cohorts_use_case = GetCustomerCohortsUseCase(state_repo)
    cohorts = await cohorts_use_case.execute()
    assert cohorts.first_time_orders == 5
    assert cohorts.loyal_vip_revenue == 2100.0

    sales_use_case = GetSalesOverviewUseCase(state_repo)
    sales = await sales_use_case.execute()
    assert sales.completed_orders == 1
    assert sales.total_revenue_usd == 50.0
