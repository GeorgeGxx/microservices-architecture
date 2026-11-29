from sqlalchemy import Column, String, DateTime, Float, Integer, JSON, Index
from datetime import datetime, timezone
from app.infrastructure.database import Base

class FunnelEventOrm(Base):
    __tablename__ = "funnel_events"
    __table_args__ = (
        Index("ix_funnel_event_type_session_created_at", "event_type", "session_id", "created_at"),
    )

    id = Column(String(36), primary_key=True)
    event_type = Column(String(50), nullable=False, index=True)
    category = Column(String(50), nullable=False, default="General")
    step = Column(String(50), nullable=True)
    session_id = Column(String(100), nullable=True, index=True)
    event_metadata = Column("metadata", JSON, nullable=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), nullable=False)

class OrderSaleOrm(Base):
    __tablename__ = "order_sales"

    id = Column(String(36), primary_key=True)
    order_number = Column(String(64), unique=True, nullable=False, index=True)
    amount = Column(Float, nullable=False)
    user_id = Column(String(100), nullable=False, index=True)
    items_count = Column(Integer, default=1, nullable=False)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), nullable=False)

class OrderPipelineStateOrm(Base):
    __tablename__ = "order_pipeline_states"

    order_number = Column(String(64), primary_key=True)
    status = Column(String(20), nullable=False, index=True)
    updated_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), nullable=False)

class SkuSaleOrm(Base):
    __tablename__ = "sku_sales"

    sku = Column(String(64), primary_key=True)
    units_sold = Column(Integer, default=0, nullable=False)
    updated_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), nullable=False)


class ProcessedAnalyticsEventOrm(Base):
    __tablename__ = "processed_analytics_events"

    event_key = Column(String(255), primary_key=True)
    topic = Column(String(100), nullable=False, index=True)
    processed_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), nullable=False)
