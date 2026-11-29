import json
import pytest
from unittest.mock import AsyncMock, MagicMock, patch
from app.infrastructure.kafka_consumer import AnalyticsKafkaConsumer

@pytest.mark.asyncio
async def test_kafka_consumer_process_payment_message():
    consumer = AnalyticsKafkaConsumer()
    payload = {
        "eventType": "PAYMENT_COMPLETED",
        "order_number": "ORD-12345",
        "amount": 250.0,
        "user_id": "cust-1",
        "items_count": 2,
    }
    raw_msg = MagicMock()
    raw_msg.topic = "payments-topic"
    raw_msg.value = json.dumps(payload).encode("utf-8")

    with patch("app.infrastructure.kafka_consumer.AsyncSessionLocal") as mock_session_cls:
        mock_session = AsyncMock()
        mock_session_cls.return_value.__aenter__.return_value = mock_session

        with patch("app.infrastructure.kafka_consumer.SqlAlchemyAnalyticsStateRepository") as mock_state_cls, \
             patch("app.infrastructure.kafka_consumer.SqlAlchemyFunnelRepository") as mock_funnel_cls:

            mock_state = AsyncMock()
            mock_funnel = AsyncMock()
            mock_state_cls.return_value = mock_state
            mock_funnel_cls.return_value = mock_funnel

            mock_funnel.count_events_by_type.return_value = {"CART_ADD": 10}
            mock_funnel.count_eligible_cart_sessions = AsyncMock(return_value=(0, 0))
            mock_state.get_sales_totals.return_value = {"completed_orders": 8}
            mock_cohort = MagicMock(
                first_time_orders=2, first_time_revenue=100.0,
                repeat_orders=3, repeat_revenue=200.0,
                loyal_vip_orders=1, loyal_vip_revenue=300.0
            )
            mock_state.get_cohort_summary.return_value = mock_cohort

            await consumer._process_message(raw_msg)

            mock_state.record_completed_order.assert_awaited_once_with("ORD-12345", 250.0, "cust-1", 2)
            mock_funnel.save_event.assert_awaited_once()

@pytest.mark.asyncio
async def test_kafka_consumer_process_invalid_message():
    consumer = AnalyticsKafkaConsumer()
    raw_msg = MagicMock()
    raw_msg.topic = "other-topic"
    raw_msg.value = b"invalid json"

    # Should not raise exception
    await consumer._process_message(raw_msg)

@pytest.mark.asyncio
async def test_kafka_consumer_process_ignored_message():
    consumer = AnalyticsKafkaConsumer()
    raw_msg = MagicMock()
    raw_msg.topic = "payments-topic"
    raw_msg.value = json.dumps({"event_type": "PAYMENT_FAILED", "status": "FAILED"}).encode("utf-8")
    await consumer._process_message(raw_msg)

@pytest.mark.asyncio
async def test_kafka_consumer_process_orders_and_fulfillment_messages():
    consumer = AnalyticsKafkaConsumer()
    order_msg = MagicMock()
    order_msg.topic = "orders-topic"
    order_msg.value = json.dumps({
        "orderNumber": "ORD-111",
        "orderStatus": "PLACED",
        "items": [{"sku": "SKU-1001", "quantity": 3}],
    }).encode("utf-8")
    with patch("app.infrastructure.kafka_consumer.AsyncSessionLocal") as mock_session_cls, \
         patch("app.infrastructure.kafka_consumer.SqlAlchemyAnalyticsStateRepository") as mock_state_cls:
        mock_session_cls.return_value.__aenter__.return_value = AsyncMock()
        mock_state = AsyncMock()
        mock_state_cls.return_value = mock_state
        await consumer._process_message(order_msg)
        mock_state.record_pipeline_status.assert_awaited_once_with("ORD-111", "PLACED")

    fulf_msg = MagicMock()
    fulf_msg.topic = "fulfillment-topic"
    fulf_msg.value = json.dumps({
        "eventType": "SHIPMENT_DISPATCHED",
        "orderNumber": "ORD-111",
    }).encode("utf-8")
    with patch("app.infrastructure.kafka_consumer.AsyncSessionLocal") as mock_session_cls, \
         patch("app.infrastructure.kafka_consumer.SqlAlchemyAnalyticsStateRepository") as mock_state_cls:
        mock_session_cls.return_value.__aenter__.return_value = AsyncMock()
        mock_state = AsyncMock()
        mock_state_cls.return_value = mock_state
        await consumer._process_message(fulf_msg)
        mock_state.record_pipeline_status.assert_awaited_once_with("ORD-111", "SHIPPED")

    cancel_msg = MagicMock()
    cancel_msg.topic = "orders-topic"
    cancel_msg.value = json.dumps({
        "orderNumber": "ORD-111",
        "orderStatus": "CANCELLED",
    }).encode("utf-8")
    with patch("app.infrastructure.kafka_consumer.AsyncSessionLocal") as mock_session_cls, \
         patch("app.infrastructure.kafka_consumer.SqlAlchemyAnalyticsStateRepository") as mock_state_cls:
        mock_session_cls.return_value.__aenter__.return_value = AsyncMock()
        mock_state = AsyncMock()
        mock_state_cls.return_value = mock_state
        await consumer._process_message(cancel_msg)
        mock_state.record_pipeline_status.assert_awaited_once_with("ORD-111", "CANCELLED")

@pytest.mark.asyncio
async def test_kafka_consumer_stop():
    import asyncio
    consumer = AnalyticsKafkaConsumer()
    consumer.is_running = True
    consumer.consumer = AsyncMock()

    task = asyncio.create_task(asyncio.sleep(10))
    consumer.consume_task = task

    await consumer.stop()

    assert task.cancelled() or task.done()
    assert consumer.is_running is False


@pytest.mark.asyncio
async def test_kafka_consumer_does_not_mark_failed_message_as_processed():
    consumer = AnalyticsKafkaConsumer()
    payload = {
        "specversion": "1.0",
        "id": "evt-retry-test-1",
        "type": "com.microservices.payments.completed",
        "source": "/payments-service",
        "data": {
            "eventType": "PAYMENT_COMPLETED",
            "order_number": "ORD-RETRY-1",
            "amount": 99.0,
            "user_id": "cust-retry",
            "items_count": 1,
        },
    }
    raw_msg = MagicMock()
    raw_msg.topic = "payments-topic"
    raw_msg.offset = 42
    raw_msg.value = json.dumps(payload).encode("utf-8")

    with patch.object(consumer, "_record_completed_payment", side_effect=RuntimeError("Transient DB failure")):
        ok = await consumer._process_message(raw_msg)
        assert ok is False
        assert "evt-retry-test-1" not in consumer._processed_event_ids

    with patch.object(consumer, "_record_completed_payment", new_callable=AsyncMock) as mock_rec:
        ok2 = await consumer._process_message(raw_msg)
        assert ok2 is True
        mock_rec.assert_awaited_once_with("ORD-RETRY-1", 99.0, "cust-retry", 1)
        assert "evt-retry-test-1" in consumer._processed_event_ids
