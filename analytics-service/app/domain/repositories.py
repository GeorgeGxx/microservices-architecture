from abc import ABC, abstractmethod
from typing import Dict, Any, Tuple
from datetime import datetime
from app.domain.models import FunnelEvent, CustomerCohortSummary

class FunnelRepository(ABC):
    @abstractmethod
    async def save_event(self, event: FunnelEvent) -> FunnelEvent:
        pass

    @abstractmethod
    async def count_events_by_type(self) -> Dict[str, int]:
        pass

    @abstractmethod
    async def count_eligible_cart_sessions(self, eligible_since: datetime, cutoff: datetime) -> Tuple[int, int]:
        """Return eligible and abandoned storefront cart-session counts."""
        pass

class AnalyticsStateRepository(ABC):
    @abstractmethod
    async def record_pipeline_status(self, order_number: str, status: str) -> None:
        """Persist an order stage transition without changing its forward progress."""
        pass

    @abstractmethod
    async def get_pipeline_status_counts(self) -> Dict[str, int]:
        """Return persisted counts for the logistics pipeline stages."""
        pass

    @abstractmethod
    async def record_completed_order(self, order_number: str, amount: float, user_id: str, items_count: int) -> None:
        pass

    @abstractmethod
    async def get_cohort_summary(self) -> CustomerCohortSummary:
        pass

    @abstractmethod
    async def get_sales_totals(self) -> Dict[str, Any]:
        pass

    @abstractmethod
    async def record_sku_sales(self, sku: str, quantity: int) -> None:
        pass

    @abstractmethod
    async def get_sku_sales(self) -> Dict[str, int]:
        pass
