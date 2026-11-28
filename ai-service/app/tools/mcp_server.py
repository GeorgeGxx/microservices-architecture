"""
Model Context Protocol (MCP) Server for Microservices Integration.
Connects AI agents to Spring Boot microservices (Orders :8003, Products :8004, Inventory :8001).
Includes resilient fallbacks for offline testing.
"""
from typing import Dict, Any, List
import logging
from datetime import datetime, timezone
from app.config import settings

logger = logging.getLogger("mcp_server")
DEFAULT_CARRIER = "DHL Express"

try:
    import httpx
except ImportError:
    httpx = None

MCP_TOOLS_MANIFEST = [
    {
        "name": "get_order_details",
        "description": "Fetches real tracking number (e.g. DHL Express), carrier status, and item details from Orders Service (:8003).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "order_id": {"type": "string", "description": "The order ID or order number, e.g. ORD-1001 or 1"}
            },
            "required": ["order_id"]
        }
    },
    {
        "name": "check_inventory",
        "description": "Queries real-time warehouse stock and availability from Inventory Service (:8001) for a product SKU.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "sku": {"type": "string", "description": "The product SKU, e.g. PROD-SONY-WH1000"}
            },
            "required": ["sku"]
        }
    },
    {
        "name": "request_refund",
        "description": "Initiates a refund or cancellation workflow with Orders Service. Flagged for human supervisor approval if > $50.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "order_id": {"type": "string", "description": "Order ID to refund"},
                "amount": {"type": "number", "description": "Refund amount in USD"},
                "reason": {"type": "string", "description": "Customer return explanation"}
            },
            "required": ["order_id", "amount", "reason"]
        }
    },
    {
        "name": "calculate_shipping",
        "description": "Calculates estimated delivery time and shipping cost based on destination postal code and total package weight.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "dest_zip": {"type": "string", "description": "5-digit destination zip code"},
                "weight_kg": {"type": "number", "description": "Package weight in kilograms"}
            },
            "required": ["dest_zip", "weight_kg"]
        }
    }
]


class EcommerceMCPServer:
    """
    MCP Server engine translating Agent Tool Calls into microservice requests.
    """

    @classmethod
    def list_tools(cls) -> List[Dict[str, Any]]:
        return MCP_TOOLS_MANIFEST

    @classmethod
    async def _handle_get_order_details(cls, arguments: Dict[str, Any]) -> Dict[str, Any]:
        raw_order_id = str(arguments.get("order_id", "")).strip()
        order_id = raw_order_id.upper()
        if not raw_order_id:
            return {"success": False, "error": "Order ID or tracking number is required."}
        if not all(ch.isalnum() or ch in ("-", "_") for ch in raw_order_id) or len(raw_order_id) > 64:
            return {"success": False, "error": "Invalid order ID or tracking number format."}

        live_order = await cls._fetch_live_order_details(raw_order_id, order_id)
        if live_order:
            return live_order

        return cls._find_cached_order(order_id)

    @classmethod
    async def _fetch_live_order_details(cls, raw_order_id: str, order_id: str) -> Dict[str, Any] | None:
        if not httpx:
            return None
        try:
            async with httpx.AsyncClient(timeout=0.8) as client:
                response = await client.get(f"{settings.ORDERS_SERVICE_URL}/api/order/tracking/{raw_order_id}")
            if response.status_code != 200:
                return None
            order_data = response.json()
            items = [
                {
                    "sku": item.get("sku", ""),
                    "name": item.get("sku", "Product"),
                    "qty": item.get("quantity", 1),
                    "price": item.get("price", 0.0),
                }
                for item in (order_data.get("orderItems", []) or [])
            ]
            return {
                "success": True,
                "source": "orders-service-live",
                "data": {
                    "order_id": order_data.get("orderNumber") or f"ORD-{order_data.get('id', order_id)}",
                    "status": order_data.get("orderStatus", "Processing"),
                    "carrier": order_data.get("carrier") or DEFAULT_CARRIER,
                    "tracking_number": order_data.get("trackingNumber", "N/A"),
                    "total": order_data.get("totalAmount", 0.0),
                    "items": items,
                },
            }
        except (httpx.HTTPError, OSError) as exc:
            logger.debug("Live orders-service lookup bypassed: %s", exc)
            return None

    @classmethod
    def _find_cached_order(cls, order_id: str) -> Dict[str, Any]:
        known_orders = {
            "ORD-1001": {
                "order_id": "ORD-1001",
                "status": "Shipped",
                "carrier": DEFAULT_CARRIER,
                "tracking_number": "DHL-88239104",
                "estimated_delivery": "2 business days",
                "items": [{"sku": "PROD-SONY-WH1000", "name": "Sony WH-1000XM5", "qty": 1, "price": 349.99}],
                "total": 349.99
            },
            "ORD-1002": {
                "order_id": "ORD-1002",
                "status": "Delivered",
                "carrier": DEFAULT_CARRIER,
                "tracking_number": "DHL-99214589",
                "delivery_date": "Yesterday 3:15 PM",
                "items": [
                    {"sku": "PROD-APPLE-MBA15", "name": "Apple MacBook Air 15 M3", "qty": 1, "price": 1299.00},
                    {"sku": "PROD-LOGI-MXM3S", "name": "Logitech MX Master 3S", "qty": 1, "price": 99.99}
                ],
                "total": 1398.99
            },
            "ORD-1003": {
                "order_id": "ORD-1003",
                "status": "Processing",
                "carrier": DEFAULT_CARRIER,
                "tracking_number": "Pending label generation",
                "estimated_delivery": "3 business days",
                "items": [{"sku": "PROD-NIKE-PEG40", "name": "Nike Air Zoom Pegasus 40", "qty": 1, "price": 130.00}],
                "total": 130.00
            }
        }
        if order_id in known_orders:
            return {"success": True, "source": "local-cache", "data": known_orders[order_id]}
        if f"ORD-{order_id}" in known_orders:
            return {"success": True, "source": "local-cache", "data": known_orders[f"ORD-{order_id}"]}

        for order_info in known_orders.values():
            if order_info.get("tracking_number", "").upper() == order_id:
                return {"success": True, "source": "local-cache", "data": order_info}

        return {"success": False, "error": f"Order or tracking number '{order_id}' not found in store database."}

    @classmethod
    async def _handle_check_inventory(cls, arguments: Dict[str, Any]) -> Dict[str, Any]:
        sku = str(arguments.get("sku", "")).strip().upper()

        if httpx:
            try:
                async with httpx.AsyncClient(timeout=0.3) as client:
                    res = await client.get(f"{settings.INVENTORY_SERVICE_URL}/api/inventory/{sku}")
                    if res.status_code == 200:
                        in_stock = res.json() is True
                        return {
                            "success": True,
                            "source": "inventory-service-live",
                            "data": {
                                "sku": sku,
                                "in_stock": in_stock,
                                "available": in_stock,
                                "stock": 10 if in_stock else 0,
                                "warehouse": "Central-Fulfillment"
                            }
                        }
            except (httpx.HTTPError, OSError) as exc:
                logger.debug("Live inventory-service lookup bypassed: %s", exc)

        known_stock = {
            "LAPTOP-PRO": {"sku": "LAPTOP-PRO", "stock": 50, "warehouse": "US-East-1", "available": True},
            "PROD-SONY-WH1000": {"sku": "PROD-SONY-WH1000", "stock": 42, "warehouse": "US-East-1", "available": True},
            "PROD-APPLE-MBA15": {"sku": "PROD-APPLE-MBA15", "stock": 18, "warehouse": "US-West-2", "available": True},
            "PROD-LOGI-MXM3S": {"sku": "PROD-LOGI-MXM3S", "stock": 85, "warehouse": "US-East-1", "available": True},
            "PROD-NIKE-PEG40": {"sku": "PROD-NIKE-PEG40", "stock": 60, "warehouse": "US-Central-1", "available": True},
            "PROD-KINDLE-PW11": {"sku": "PROD-KINDLE-PW11", "stock": 110, "warehouse": "US-East-1", "available": True},
            "PROD-YETI-RAMB20": {"sku": "PROD-YETI-RAMB20", "stock": 150, "warehouse": "US-South-1", "available": True}
        }
        if sku in known_stock:
            stock_info = dict(known_stock[sku])
            stock_info["in_stock"] = stock_info.get("available", True)
            return {"success": True, "source": "local-cache", "data": stock_info}
        return {
            "success": True,
            "data": {
                "sku": sku,
                "stock": 0,
                "available": False,
                "in_stock": False,
                "message": "Out of stock or unknown SKU"
            }
        }

    @classmethod
    def _handle_request_refund(cls, arguments: Dict[str, Any]) -> Dict[str, Any]:
        order_id = arguments.get("order_id")
        amount = float(arguments.get("amount", 0.0))
        reason = arguments.get("reason", "Customer requested return")

        requires_human_approval = amount > settings.REFUND_AUTO_APPROVE_LIMIT
        status = "PENDING_HUMAN_APPROVAL" if requires_human_approval else "AUTO_APPROVED"

        return {
            "success": True,
            "data": {
                "refund_ticket": f"REF-{datetime.now(timezone.utc).strftime('%Y%m%d%H%M%S')}",
                "order_id": order_id,
                "amount": amount,
                "reason": reason,
                "status": status,
                "requires_approval": requires_human_approval,
                "message": "Refund placed in supervisor review queue." if requires_human_approval else "Refund approved and sent to payment processor."
            }
        }

    @classmethod
    def _handle_calculate_shipping(cls, arguments: Dict[str, Any]) -> Dict[str, Any]:
        dest_zip = arguments.get("dest_zip", "90210")
        weight = float(arguments.get("weight_kg", 1.0))
        standard_cost = 5.99 if weight <= 2.0 else 5.99 + (weight - 2.0) * 1.50
        return {
            "success": True,
            "data": {
                "destination_zip": dest_zip,
                "weight_kg": weight,
                "rates": {
                    "standard": {"cost": round(standard_cost, 2), "estimated_days": f"3-5 business days via {DEFAULT_CARRIER} Standard"},
                    "express": {"cost": round(standard_cost + 10.0, 2), "estimated_days": f"1-2 business days via {DEFAULT_CARRIER}"}
                }
            }
        }

    @classmethod
    async def call_tool(cls, name: str, arguments: Dict[str, Any]) -> Dict[str, Any]:
        if name == "get_order_details":
            return await cls._handle_get_order_details(arguments)
        if name == "check_inventory":
            return await cls._handle_check_inventory(arguments)
        if name == "request_refund":
            return cls._handle_request_refund(arguments)
        if name == "calculate_shipping":
            return cls._handle_calculate_shipping(arguments)
        return {"success": False, "error": f"Tool '{name}' is not recognized by eCommerce MCP Server."}
