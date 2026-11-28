import pytest
import json
from app.tools.mcp_server import EcommerceMCPServer
from app.tools.mcp_adapter import (
    get_all_ecommerce_tools,
    get_order_details,
    check_inventory,
    request_refund,
    calculate_shipping
)


@pytest.mark.asyncio
async def test_mcp_check_inventory_known():
    res = await EcommerceMCPServer.call_tool("check_inventory", {"sku": "LAPTOP-PRO"})
    assert res["success"] is True
    assert res["data"]["available"] is True
    assert res["data"]["stock"] > 0


@pytest.mark.asyncio
async def test_mcp_check_inventory_unknown():
    res = await EcommerceMCPServer.call_tool("check_inventory", {"sku": "UNKNOWN-SKU-999"})
    assert res["success"] is True
    assert res["data"]["available"] is False
    assert res["data"]["stock"] == 0


@pytest.mark.asyncio
async def test_mcp_calculate_shipping():
    res_std = await EcommerceMCPServer.call_tool("calculate_shipping", {"dest_zip": "90210", "weight_kg": 1.5})
    assert res_std["success"] is True
    assert res_std["data"]["rates"]["standard"]["cost"] == 5.99

    res_heavy = await EcommerceMCPServer.call_tool("calculate_shipping", {"dest_zip": "10001", "weight_kg": 4.0})
    assert res_heavy["success"] is True
    assert res_heavy["data"]["rates"]["standard"]["cost"] > 5.99


@pytest.mark.asyncio
async def test_mcp_unknown_tool():
    res = await EcommerceMCPServer.call_tool("non_existent_tool", {})
    assert res["success"] is False
    assert "not recognized" in res["error"]


@pytest.mark.asyncio
async def test_mcp_get_order_details_variations():
    res_ord = await EcommerceMCPServer.call_tool("get_order_details", {"order_id": "ORD-1001"})
    assert res_ord["success"] is True
    assert res_ord["data"]["order_id"] == "ORD-1001"

    res_num = await EcommerceMCPServer.call_tool("get_order_details", {"order_id": "1001"})
    assert res_num["success"] is True
    assert res_num["data"]["order_id"] == "ORD-1001"

    res_track = await EcommerceMCPServer.call_tool("get_order_details", {"order_id": "DHL-88239104"})
    assert res_track["success"] is True
    assert res_track["data"]["order_id"] == "ORD-1001"

    res_missing = await EcommerceMCPServer.call_tool("get_order_details", {"order_id": "FDX-NONEXISTENT999"})
    assert res_missing["success"] is False
    assert "not found" in res_missing["error"]

    res_empty = await EcommerceMCPServer.call_tool("get_order_details", {"order_id": ""})
    assert res_empty["success"] is False


@pytest.mark.asyncio
async def test_mcp_get_order_details_rejects_invalid_identifiers():
    traversal = await EcommerceMCPServer.call_tool("get_order_details", {"order_id": "../ORD-1001"})
    oversized = await EcommerceMCPServer.call_tool("get_order_details", {"order_id": "A" * 65})

    assert traversal["success"] is False
    assert "Invalid order ID" in traversal["error"]
    assert oversized["success"] is False
    assert "Invalid order ID" in oversized["error"]


@pytest.mark.asyncio
async def test_mcp_adapter_tools_registered():
    tools = get_all_ecommerce_tools()
    assert len(tools) == 4
    tool_names = [t.name for t in tools]
    assert "get_order_details" in tool_names
    assert "check_inventory" in tool_names
    assert "request_refund" in tool_names
    assert "calculate_shipping" in tool_names


@pytest.mark.asyncio
async def test_mcp_adapter_async_invocation():
    res_order = await get_order_details.ainvoke({"order_id": "ORD-1001"})
    data_order = json.loads(res_order)
    assert data_order["success"] is True

    res_inv = await check_inventory.ainvoke({"sku": "PROD-SONY-WH1000"})
    data_inv = json.loads(res_inv)
    assert data_inv["success"] is True

    res_ref = await request_refund.ainvoke({"order_id": "ORD-1001", "amount": 20.0, "reason": "Wrong item"})
    data_ref = json.loads(res_ref)
    assert data_ref["success"] is True

    res_ship = await calculate_shipping.ainvoke({"dest_zip": "90210", "weight_kg": 2.0})
    data_ship = json.loads(res_ship)
    assert data_ship["success"] is True
