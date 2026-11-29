import uuid
from typing import Dict, Any
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy import select, func, case, exists
from sqlalchemy.dialects.postgresql import insert as pg_insert
from datetime import datetime, timezone
from app.domain.models import FunnelEvent, CustomerCohortSummary
from app.domain.repositories import FunnelRepository, AnalyticsStateRepository
from app.infrastructure.orm_models import FunnelEventOrm, OrderPipelineStateOrm, OrderSaleOrm, SkuSaleOrm

class SqlAlchemyFunnelRepository(FunnelRepository):
    def __init__(self, session: AsyncSession):
        self.session = session

    async def save_event(self, event: FunnelEvent) -> FunnelEvent:
        orm = FunnelEventOrm(
            id=event.id,
            event_type=event.event_type.value,
            category=event.category,
            step=event.step,
            session_id=event.session_id,
            event_metadata=event.metadata,
            created_at=event.created_at,
        )
        self.session.add(orm)
        await self.session.commit()
        return event

    async def count_events_by_type(self) -> Dict[str, int]:
        stmt = select(FunnelEventOrm.event_type, func.count(FunnelEventOrm.id)).group_by(FunnelEventOrm.event_type)
        result = await self.session.execute(stmt)
        return {row[0]: row[1] for row in result.all()}

    async def count_eligible_cart_sessions(self, eligible_since: datetime, cutoff: datetime) -> tuple[int, int]:
        source_is_storefront = FunnelEventOrm.event_metadata["source"].as_string() == "storefront"
        recent_carts = (
            select(
                FunnelEventOrm.session_id.label("session_id"),
                FunnelEventOrm.created_at.label("cart_at"),
            )
            .where(
                FunnelEventOrm.event_type == "CART_ADD",
                FunnelEventOrm.session_id.is_not(None),
                FunnelEventOrm.created_at.between(eligible_since, cutoff),
                source_is_storefront,
            )
            .subquery()
        )
        eligible_carts = (
            select(
                recent_carts.c.session_id,
                func.max(recent_carts.c.cart_at).label("last_cart_at"),
            )
            .group_by(recent_carts.c.session_id)
            .subquery()
        )
        newer_cart_exists = exists(
            select(FunnelEventOrm.id).where(
                FunnelEventOrm.event_type == "CART_ADD",
                FunnelEventOrm.session_id == eligible_carts.c.session_id,
                FunnelEventOrm.created_at > eligible_carts.c.last_cart_at,
                source_is_storefront,
            )
        )
        purchase_exists = exists(
            select(FunnelEventOrm.id).where(
                FunnelEventOrm.event_type == "PURCHASE_COMPLETED",
                FunnelEventOrm.session_id == eligible_carts.c.session_id,
                FunnelEventOrm.created_at >= eligible_carts.c.last_cart_at,
                source_is_storefront,
            )
        )
        stmt = select(
            func.count(eligible_carts.c.session_id),
            func.coalesce(func.sum(case((~purchase_exists, 1), else_=0)), 0),
        ).select_from(eligible_carts).where(~newer_cart_exists)
        result = await self.session.execute(stmt)
        eligible_count, abandoned_count = result.one()
        return int(eligible_count or 0), int(abandoned_count or 0)

class SqlAlchemyAnalyticsStateRepository(AnalyticsStateRepository):
    def __init__(self, session: AsyncSession):
        self.session = session

    async def record_pipeline_status(self, order_number: str, status: str) -> None:
        if not order_number or status not in {"PLACED", "SHIPPED", "DELIVERED", "CANCELLED"}:
            return

        current_rank = case(
            (OrderPipelineStateOrm.status == "CANCELLED", 4),
            (OrderPipelineStateOrm.status == "DELIVERED", 3),
            (OrderPipelineStateOrm.status == "SHIPPED", 2),
            (OrderPipelineStateOrm.status == "PLACED", 1),
            else_=0,
        )
        incoming_rank = {"PLACED": 1, "SHIPPED": 2, "DELIVERED": 3, "CANCELLED": 4}[status]
        stmt = pg_insert(OrderPipelineStateOrm).values(
            order_number=order_number,
            status=status,
            updated_at=datetime.now(timezone.utc),
        )
        stmt = stmt.on_conflict_do_update(
            index_elements=[OrderPipelineStateOrm.order_number],
            set_={
                "status": case(
                    (current_rank < incoming_rank, status),
                    else_=OrderPipelineStateOrm.status,
                ),
                "updated_at": datetime.now(timezone.utc),
            },
        )
        await self.session.execute(stmt)
        await self.session.commit()

    async def get_pipeline_status_counts(self) -> Dict[str, int]:
        stmt = select(OrderPipelineStateOrm.status, func.count(OrderPipelineStateOrm.order_number)).group_by(
            OrderPipelineStateOrm.status
        )
        result = await self.session.execute(stmt)
        return {status: int(count) for status, count in result.all()}

    async def record_completed_order(self, order_number: str, amount: float, user_id: str, items_count: int) -> None:
        # Check if already recorded (idempotent)
        existing = await self.session.execute(select(OrderSaleOrm).where(OrderSaleOrm.order_number == order_number))
        if existing.scalar_one_or_none():
            return

        sale = OrderSaleOrm(
            id=str(uuid.uuid4()),
            order_number=order_number,
            amount=amount,
            user_id=user_id or "guest",
            items_count=items_count or 1,
        )
        self.session.add(sale)
        await self.session.commit()

    async def get_cohort_summary(self) -> CustomerCohortSummary:
        # Group sales by user
        stmt = select(
            OrderSaleOrm.user_id,
            func.count(OrderSaleOrm.id).label("order_count"),
            func.sum(OrderSaleOrm.amount).label("total_spend"),
        ).where(OrderSaleOrm.user_id != "guest").group_by(OrderSaleOrm.user_id)

        result = await self.session.execute(stmt)
        rows = result.all()

        first_time_orders, first_time_rev = 0, 0.0
        repeat_orders, repeat_rev = 0, 0.0
        vip_orders, vip_rev = 0, 0.0

        for row in rows:
            count = row.order_count
            spend = float(row.total_spend or 0.0)

            if count <= 1:
                first_time_orders += count
                first_time_rev += spend
            elif count <= 4:
                repeat_orders += count
                repeat_rev += spend
            else:
                vip_orders += count
                vip_rev += spend

        return CustomerCohortSummary(
            first_time_orders=first_time_orders,
            first_time_revenue=first_time_rev,
            repeat_orders=repeat_orders,
            repeat_revenue=repeat_rev,
            loyal_vip_orders=vip_orders,
            loyal_vip_revenue=vip_rev,
        )

    async def get_sales_totals(self) -> Dict[str, Any]:
        stmt = select(
            func.count(OrderSaleOrm.id),
            func.coalesce(func.sum(OrderSaleOrm.amount), 0.0),
            func.coalesce(func.sum(OrderSaleOrm.items_count), 0),
        )
        result = await self.session.execute(stmt)
        total_count, total_rev, total_items = result.one()

        # Basket sizes
        sales_stmt = select(OrderSaleOrm.items_count)
        items_result = await self.session.execute(sales_stmt)
        basket_counts = {"single_item": 0, "2_3_items": 0, "bulk_4_plus": 0}
        for item in items_result.scalars():
            if item <= 1:
                basket_counts["single_item"] += 1
            elif item <= 3:
                basket_counts["2_3_items"] += 1
            else:
                basket_counts["bulk_4_plus"] += 1

        return {
            "completed_orders": int(total_count or 0),
            "total_revenue_usd": float(total_rev or 0.0),
            "total_items_sold": int(total_items or 0),
            "basket_sizes": basket_counts,
        }

    async def record_sku_sales(self, sku: str, quantity: int) -> None:
        if not sku or quantity <= 0:
            return
        existing = await self.session.execute(select(SkuSaleOrm).where(SkuSaleOrm.sku == sku))
        row = existing.scalar_one_or_none()
        if row:
            row.units_sold += quantity
            row.updated_at = datetime.now(timezone.utc)
        else:
            new_row = SkuSaleOrm(sku=sku, units_sold=quantity)
            self.session.add(new_row)
        await self.session.commit()

    async def get_sku_sales(self) -> Dict[str, int]:
        stmt = select(SkuSaleOrm.sku, SkuSaleOrm.units_sold)
        result = await self.session.execute(stmt)
        return {row[0]: row[1] for row in result.all()}
