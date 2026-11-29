#!/usr/bin/env python3
r"""
==============================================================================
Enterprise Microservices Simulation Super-Script (simulate.py)
Consolidates:
  1. Traffic Simulation: Realistic shopping sessions, catalog browsing,
     cart additions, Keycloak-authenticated checkout, Kafka events.
  2. Edge Rate-Limiting & DDoS Probe: Concurrent flood against frontend rate
     limiter (20 req/s threshold) to test 429 backoff and edge protection.
  3. Chaos Engineering & Resilience: Concurrent high-load, out-of-stock SKUs,
     circuit breaker tripping, idempotency conflict handling.

Orchestrator Commands (platform-minikube.ps1):
  .\platform-minikube.ps1 simulate [-Orders 20] [-Concurrency 4] [-Continuous]
  .\platform-minikube.ps1 ddos [-Level amber|red] [-Duration 30] [-Workers 32] [-SingleSource] [-NoAuth]
  .\platform-minikube.ps1 chaos [-ChaosRuns 30] [-Concurrency 4]
  .\platform-minikube.ps1 chaos-drills [-ChaosRuns 30] [-Concurrency 4]
==============================================================================
"""

import os
import sys
import time
import uuid
import random
import urllib.request
import urllib.error
import urllib.parse
import json
import threading
import itertools
import statistics
import argparse
from concurrent.futures import ThreadPoolExecutor

# Terminal encoding for Windows compatibility
if hasattr(sys.stdout, 'reconfigure'):
    try:
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    except Exception:
        pass

# ==============================================================================
# Helper Functions & Constants
# ==============================================================================
DEFAULT_ROUTER_URL = "http://127.0.0.1:8080"
DEFAULT_FRONTEND = "http://127.0.0.1:5173"
DEFAULT_KEYCLOAK = "http://127.0.0.1:8181"

CATALOG_ITEMS = [
    {"sku": "LAPTOP-PRO", "price": 1499.99, "name": "Laptop Pro 16\""},
    {"sku": "000001", "price": 69.99, "name": "Pro Mechanical Keyboard"},
    {"sku": "000002", "price": 49.99, "name": "Pro Gaming Mouse"},
    {"sku": "000003", "price": 299.99, "name": "USB-C Multi-Port Hub"},
]

FORWARDED_CLIENT_IPS = [
    '198.51.100.42', '203.0.113.88', '45.33.32.156', '185.220.101.5',
    '104.244.76.13', '91.240.118.221', '194.26.29.112', '172.67.182.99',
    '89.248.165.71', '185.156.73.45', '192.0.2.14', '198.18.0.55'
]

def get_keycloak_secret():
    secret = os.getenv("KEYCLOAK_CLIENT_SECRET", "")
    if not secret and os.path.exists(".env"):
        try:
            with open(".env", "r", encoding="utf-8") as f:
                for line in f:
                    if line.startswith("KEYCLOAK_CLIENT_SECRET="):
                        secret = line.strip().split("=", 1)[1].strip()
                        break
        except Exception:
            pass
    return secret

def acquire_jwt(keycloak_url):
    secret = get_keycloak_secret()
    if not secret:
        print("[\033[91mERROR\033[0m] KEYCLOAK_CLIENT_SECRET is missing. Set it in the environment or .env (bootstrap-keycloak.ps1 provisions it).")
        return ""
    token_url = f"{keycloak_url}/realms/microservices-realm/protocol/openid-connect/token"
    payload = urllib.parse.urlencode({
        "grant_type": "password",
        "client_id": "microservices_client",
        "client_secret": secret,
        "username": "admin_user",
        "password": "admin"
    }).encode("utf-8")

    req = urllib.request.Request(token_url, data=payload, method="POST")
    req.add_header("Content-Type", "application/x-www-form-urlencoded")
    try:
        # nosemgrep: python.lang.security.audit.dynamic-urllib-use-detected.dynamic-urllib-use-detected
        with urllib.request.urlopen(req, timeout=5) as resp:
            data = json.loads(resp.read().decode("utf-8"))
            return data.get("access_token", "")
    except Exception as e:
        print(f"[\033[93mWARN\033[0m] Could not acquire Keycloak token: {e}")
        return ""


# ==============================================================================
# 1. Traffic Simulator
# ==============================================================================
class TrafficSimulator:
    def __init__(self, router_url, keycloak_url, frontend_url=DEFAULT_FRONTEND, orders=15, concurrency=3, continuous=False):
        self.router_url = router_url
        self.keycloak_url = keycloak_url
        self.frontend_url = frontend_url.rstrip("/")
        self.total_orders = orders
        self.concurrency = concurrency
        self.continuous = continuous
        self.token = ""
        self.orders_placed = 0
        self.orders_cancelled = 0
        self.units_sold = 0
        self.total_revenue = 0.0
        self.latencies = []
        self.lock = threading.Lock()

    def run(self):
        print("\n\033[96m================================================================================\033[0m")
        print(" \033[96m🛒 SCENARIO: Legitimate E-Commerce User Traffic Simulator\033[0m")
        print(f" Target Gateway: {self.router_url} | Target Orders: {self.total_orders} | Concurrency: {self.concurrency}")
        print("\033[96m================================================================================\033[0m")

        self.token = acquire_jwt(self.keycloak_url)
        if self.token:
            print("  [\033[92mOK\033[0m] Keycloak JWT Token acquired successfully.")
        else:
            raise SystemExit("[ERROR] Traffic scenario requires a Keycloak token; no traffic was sent.")

        run_num = 0
        while True:
            run_num += 1
            start_time = time.time()
            with ThreadPoolExecutor(max_workers=self.concurrency) as executor:
                futures = [executor.submit(self._session_worker, i) for i in range(self.total_orders)]
                for f in futures:
                    try:
                        f.result()
                    except Exception:
                        pass

            elapsed = max(time.time() - start_time, 0.001)
            self._print_stats(elapsed, run_num)

            if not self.continuous:
                break
            time.sleep(2)

    def _record_funnel_event(
        self,
        event_type: str,
        session_id: str,
        category: str = "General",
        step: str = "",
        order_number: str | None = None,
    ):
        headers = {"Content-Type": "application/json"}
        orders_payload = json.dumps({"eventType": event_type, "category": category, "step": step}).encode("utf-8")
        analytics_payload = json.dumps({
            "event_type": event_type,
            "category": category,
            "step": step or None,
            "session_id": session_id,
            "metadata": {
                "source": "synthetic_test",
                **({"order_number": order_number} if order_number else {}),
            },
        }).encode("utf-8")
        destinations = [(f"{self.frontend_url}/api/v1/analytics/events", analytics_payload)]
        if event_type != "PURCHASE_COMPLETED":
            destinations.append((f"{self.frontend_url}/api/order/funnel", orders_payload))
        for url, data in destinations:
            try:
                req = urllib.request.Request(url, data=data, headers=headers, method="POST")
                # nosemgrep: python.lang.security.audit.dynamic-urllib-use-detected.dynamic-urllib-use-detected
                with urllib.request.urlopen(req, timeout=3) as _:
                    pass
            except Exception:
                pass

    def _session_worker(self, session_id):
        # 1. Browse catalog (Federated GraphQL Query)
        t0 = time.time()
        browse_query = json.dumps({"query": "query { products { sku name price } }"}).encode("utf-8")
        headers = {"Content-Type": "application/json"}
        if self.token:
            headers["Authorization"] = f"Bearer {self.token}"

        try:
            req = urllib.request.Request(f"{self.router_url.rstrip('/')}/graphql", data=browse_query, headers=headers, method="POST")
            # nosemgrep: python.lang.security.audit.dynamic-urllib-use-detected.dynamic-urllib-use-detected
            with urllib.request.urlopen(req, timeout=5) as r:
                r.read()
        except Exception:
            pass
        self.latencies.append(time.time() - t0)

        # 2. Select item and add to cart (Conversion Funnel Step 1: CART_ADD)
        item = random.choice(CATALOG_ITEMS)
        qty = random.randint(1, 3)
        category = "Electronics" if "00000" in item["sku"] else "Computers"
        self._record_funnel_event("CART_ADD", session_id, category, "cart")

        # Realistic Shopper Journey: ~65% abandon cart before starting checkout (industry standard ~70%)
        if random.random() < 0.65:
            return

        # 3. Start Checkout (Conversion Funnel Step 2: CHECKOUT_START)
        self._record_funnel_event("CHECKOUT_START", session_id, category, "checkout")

        # ~15% drop-off during checkout address/shipping selection
        if random.random() < 0.15:
            return

        # 4. Reach Payment Step (Conversion Funnel Step 3: CHECKOUT_STEP)
        self._record_funnel_event("CHECKOUT_STEP", session_id, category, "PAYMENT")

        # ~10% drop-off at final payment authorization
        if random.random() < 0.10:
            return

        # 5. Finalize Purchase (Conversion Funnel Step 4: ORDER_PLACED via GraphQL Mutation)
        subtotal = round(item["price"] * qty, 2)

        order_mutation = """
        mutation PlaceOrder($input: PlaceOrderInput!) {
          placeOrder(input: $input) {
            id
            orderNumber
            totalAmount
            orderStatus
            trackingNumber
          }
        }
        """

        order_payload = json.dumps({
            "query": order_mutation,
            "variables": {
                "input": {
                    "orderItems": [
                        {
                            "sku": item["sku"],
                            "price": item["price"],
                            "quantity": qty
                        }
                    ],
                    "customerName": "Simulated Shopper",
                    "customerEmail": "shopper@example.com",
                    "shippingAddress": "742 Evergreen Terrace",
                    "city": "Springfield",
                    "postalCode": "97477",
                    "phone": "+15551234567",
                    "deliveryMethod": "STANDARD",
                    "paymentMethod": "CARD_VISA"
                }
            }
        }).encode("utf-8")

        order_headers = {
            "Content-Type": "application/json",
            "X-Idempotency-Key": str(uuid.uuid4())
        }
        if self.token:
            order_headers["Authorization"] = f"Bearer {self.token}"

        t1 = time.time()
        order_created = False
        order_number = None
        try:
            req = urllib.request.Request(f"{self.router_url.rstrip('/')}/graphql", data=order_payload, headers=order_headers, method="POST")
            # nosemgrep: python.lang.security.audit.dynamic-urllib-use-detected.dynamic-urllib-use-detected
            with urllib.request.urlopen(req, timeout=10) as resp:
                if resp.status in (200, 201):
                    res_json = json.loads(resp.read().decode("utf-8"))
                    if res_json.get("data") and res_json["data"].get("placeOrder"):
                        order_created = True
                        order_number = res_json["data"]["placeOrder"].get("orderNumber")
                        with self.lock:
                            self.orders_placed += 1
                            self.units_sold += qty
                            self.total_revenue += subtotal
        except Exception:
            pass
        self.latencies.append(time.time() - t1)
        if order_created:
            self._record_funnel_event("PURCHASE_COMPLETED", session_id, category, order_number=order_number)

    def _print_stats(self, elapsed, run_num):
        avg_lat = (statistics.mean(self.latencies) * 1000) if self.latencies else 0
        p95_lat = (statistics.quantiles(self.latencies, n=20)[18] * 1000) if len(self.latencies) >= 20 else avg_lat
        print(f"\n[\033[92mTRAFFIC REPORT #{run_num}\033[0m] Completed in {elapsed:.2f}s:")
        print(f"  • Orders Placed: {self.orders_placed}")
        print(f"  • Units Sold:    {self.units_sold}")
        print(f"  • Total Revenue: ${self.total_revenue:,.2f}")
        print(f"  • Latency (Avg): {avg_lat:.1f}ms | p95: {p95_lat:.1f}ms")


# ==============================================================================
# 2. DDoS & Rate-Limit Attacker
# ==============================================================================
class GraphQLFloodProbe:
    def __init__(self, edge_url, keycloak_url, duration=30, distributed=True, no_auth=False, workers=12, delay_ms=0, target_rps=0):
        self.edge_url = edge_url
        self.keycloak_url = keycloak_url
        self.duration = duration
        self.distributed = distributed
        self.no_auth = no_auth
        self.target_rps = max(0, target_rps)
        if self.target_rps > 0:
            # Dynamically size worker threads to cleanly hit target dispatch rate
            self.workers = min(max(2, (self.target_rps + 9) // 10), 32)
        else:
            self.workers = max(1, workers)
        self.delay_ms = max(0, delay_ms)
        self.request_count = 0
        self.status_counts = {}
        self.lock = threading.Lock()
        self.rps_lock = threading.Lock()
        self.next_req_time = time.time()

    def run(self):
        print("\n\033[91m================================================================================\033[0m")
        print(" \033[91m⚡ SCENARIO: Concurrent GraphQL Flood / Edge Rate-Limit Probe\033[0m")
        rate_desc = f"{self.target_rps} req/s targeted" if self.target_rps > 0 else "unlimited flood"
        print(f" Target frontend edge endpoint: {self.edge_url.rstrip('/')}/graphql | Duration: {self.duration}s | Workers: {self.workers} | Rate: {rate_desc}")
        if self.distributed:
            print(" Synthetic X-Forwarded-For values are sent for spoofing-resistance checks; the limiter keys on the real socket peer.")
        print("\033[91m================================================================================\033[0m")

        token = "" if self.no_auth else acquire_jwt(self.keycloak_url)
        if not self.no_auth and not token:
            raise SystemExit("[ERROR] DDoS scenario requires a Keycloak token unless --no-auth is explicitly set; no load was sent.")
        stop_event = threading.Event()

        def flood_worker(worker_id):
            ip_cycler = itertools.cycle(FORWARDED_CLIENT_IPS) if self.distributed else itertools.cycle(["192.0.2.1"])
            interval = (1.0 / self.target_rps) if self.target_rps > 0 else 0
            while not stop_event.is_set():
                if interval > 0:
                    with self.rps_lock:
                        now = time.time()
                        if self.next_req_time < now:
                            self.next_req_time = now
                        scheduled_time = self.next_req_time
                        self.next_req_time += interval
                    delay = scheduled_time - now
                    if delay > 0:
                        time.sleep(delay)
                ip = next(ip_cycler)
                headers = {"Content-Type": "application/json", "User-Agent": f"Load-Worker-{worker_id}"}
                if self.distributed:
                    headers["X-Forwarded-For"] = ip
                if token:
                    headers["Authorization"] = f"Bearer {token}"

                query = json.dumps({"query": "{ __typename }"}).encode("utf-8")
                req = urllib.request.Request(
                    f"{self.edge_url.rstrip('/')}/graphql",
                    data=query,
                    headers=headers,
                    method="POST",
                )
                try:
                    # nosemgrep: python.lang.security.audit.dynamic-urllib-use-detected.dynamic-urllib-use-detected
                    with urllib.request.urlopen(req, timeout=2) as resp:
                        code = resp.status
                except urllib.error.HTTPError as e:
                    code = e.code
                except Exception:
                    code = 599

                with self.lock:
                    self.request_count += 1
                    self.status_counts[code] = self.status_counts.get(code, 0) + 1
                if self.delay_ms > 0:
                    time.sleep(self.delay_ms / 1000.0)

        threads = []
        for i in range(self.workers):
            t = threading.Thread(target=flood_worker, args=(i,))
            t.daemon = True
            threads.append(t)
            t.start()

        time.sleep(self.duration)
        stop_event.set()
        for t in threads:
            t.join(timeout=1)

        print(f"\n[\033[91mGRAPHQL LOAD REPORT\033[0m] Completed in {self.duration}s:")
        print(f"  • Total Requests Dispatched: {self.request_count} ({self.request_count / max(self.duration, 1):.1f} req/s)")
        print("  • HTTP Status Breakdown:")
        for code, count in sorted(self.status_counts.items()):
            color = "\033[92m" if code in (200, 201) else ("\033[93m" if code == 429 else "\033[91m")
            label = "OK" if code in (200, 201) else ("RATE-LIMITED" if code == 429 else "ERROR/BLOCKED")
            print(f"    {color}[HTTP {code}]\033[0m {label}: {count} ({count * 100 / max(self.request_count, 1):.1f}%)")
        if self.status_counts.get(429, 0):
            print("  • Actual client IPs and per-IP blocks: query the frontend 429 access logs in Grafana/Loki.")
        else:
            print("  • No HTTP 429 observed. Confirm this request reaches the frontend edge limiter and inspect its Nginx logs.")


# ==============================================================================
# 3. Chaos Engineering & Resilience Tester
# ==============================================================================
class ChaosTester:
    def __init__(self, router_url, keycloak_url, runs=30, concurrency=6):
        self.router_url = router_url
        self.keycloak_url = keycloak_url
        self.runs = runs
        self.concurrency = concurrency
        self.token = ""
        self.results = {"success": 0, "rate_limited": 0, "upstream_unavailable": 0, "business_rejected": 0, "errors": 0}
        self.lock = threading.Lock()

    def run(self):
        print("\n\033[95m================================================================================\033[0m")
        print(" \033[95m🌪️ SCENARIO: GraphQL Checkout Validation & Upstream Resilience\033[0m")
        print(f" Target Gateway: {self.router_url} | Chaos Runs: {self.runs} | Concurrency: {self.concurrency}")
        print("\033[95m================================================================================\033[0m")

        self.token = acquire_jwt(self.keycloak_url)
        if not self.token:
            raise SystemExit("[ERROR] Chaos scenario requires a Keycloak token; no mutations were sent.")

        with ThreadPoolExecutor(max_workers=self.concurrency) as executor:
            futures = [executor.submit(self._chaos_worker, i) for i in range(self.runs)]
            for f in futures:
                try:
                    f.result()
                except Exception:
                    pass

        print(f"\n[\033[95mCHAOS RESILIENCE REPORT\033[0m] Completed {self.runs} chaos iterations:")
        print(f"  • Successful Checkouts:       {self.results['success']}")
        print(f"  • Rate Limited (HTTP 429):    {self.results['rate_limited']}")
        print(f"  • HTTP 503/504 Upstream Errors: {self.results['upstream_unavailable']}")
        print(f"  • GraphQL Business Rejections:  {self.results['business_rejected']}")
        print(f"  • Other GraphQL / Transport Errors: {self.results['errors']}")

    def _chaos_worker(self, worker_id):
        # Rotate between valid, out of stock, and invalid skus
        scenario_type = worker_id % 3
        if scenario_type == 0:
            sku = "LAPTOP-PRO"
            price = 28999.99
        elif scenario_type == 1:
            sku = "000004"  # Stock = 0
            price = 2199.00
        else:
            sku = f"NON-EXISTENT-{uuid.uuid4().hex[:6].upper()}"
            price = 999.00

        payload = json.dumps({
            "query": """
                mutation PlaceOrder($input: PlaceOrderInput!) {
                  placeOrder(input: $input) { id orderNumber }
                }
            """,
            "variables": {
                "input": {
                    "orderItems": [{"sku": sku, "price": price, "quantity": random.randint(1, 2)}],
                    "customerName": "Chaos Test Runner",
                    "customerEmail": f"chaos-{uuid.uuid4().hex[:8]}@example.com",
                    "shippingAddress": "1 Test Street",
                    "city": "Test City",
                    "postalCode": "00000",
                    "phone": "+10000000000",
                    "deliveryMethod": "STANDARD",
                    "paymentMethod": "CARD_VISA",
                }
            },
        }).encode("utf-8")
        headers = {"Content-Type": "application/json", "X-Idempotency-Key": str(uuid.uuid4())}
        if self.token:
            headers["Authorization"] = f"Bearer {self.token}"

        try:
            req = urllib.request.Request(f"{self.router_url.rstrip('/')}/graphql", data=payload, headers=headers, method="POST")
            # nosemgrep: python.lang.security.audit.dynamic-urllib-use-detected.dynamic-urllib-use-detected
            with urllib.request.urlopen(req, timeout=3) as resp:
                result = json.loads(resp.read().decode("utf-8"))
                if result.get("data", {}).get("placeOrder"):
                    with self.lock:
                        self.results["success"] += 1
                elif result.get("errors"):
                    err_payload = json.dumps(result["errors"]).lower()
                    is_business = any(term in err_payload for term in ("stock", "available", "sku", "quantity", "price", "validation", "insufficient", "not exist", "not found", "bad_request"))
                    category = "business_rejected" if is_business else "errors"
                    with self.lock:
                        self.results[category] += 1
                else:
                    with self.lock:
                        self.results["errors"] += 1
        except urllib.error.HTTPError as e:
            with self.lock:
                if e.code == 429:
                    self.results["rate_limited"] += 1
                elif e.code in (400, 404, 422):
                    self.results["business_rejected"] += 1
                elif e.code in (503, 504):
                    self.results["upstream_unavailable"] += 1
                else:
                    self.results["errors"] += 1
        except Exception:
            with self.lock:
                self.results["errors"] += 1


# ==============================================================================
# Main Dispatcher
# ==============================================================================
def main():
    parser = argparse.ArgumentParser(description="Enterprise Microservices Simulation Super-Script")
    parser.add_argument("--scenario", choices=["traffic", "ddos", "chaos", "all"], default="traffic", help="Simulation scenario to execute")
    parser.add_argument("--router-url", default=os.getenv("COSMO_ROUTER_URL", DEFAULT_ROUTER_URL), help="Cosmo Router base URL")
    parser.add_argument("--frontend-url", default=os.getenv("FRONTEND_URL", DEFAULT_FRONTEND), help="Frontend/Nginx URL for REST funnel endpoints")
    parser.add_argument("--ddos-url", default=os.getenv("DDOS_EDGE_URL", os.getenv("FRONTEND_URL", DEFAULT_FRONTEND)), help="Frontend/Nginx edge URL for DDoS and rate-limit probes")
    parser.add_argument("--keycloak", default=os.getenv("KEYCLOAK_URL", DEFAULT_KEYCLOAK), help="Keycloak URL")
    parser.add_argument("--orders", type=int, default=15, help="Number of orders to place (traffic)")
    parser.add_argument("--concurrency", type=int, default=4, help="Thread concurrency")
    parser.add_argument("--continuous", action="store_true", help="Run traffic simulation continuously")
    parser.add_argument("--duration", type=int, default=30, help="DDoS attack duration in seconds")
    parser.add_argument("--workers", type=int, default=32, help="Concurrent workers for the DDoS probe (sized to exceed the frontend's 20 req/s limiter on a local cluster)")
    parser.add_argument("--distributed", dest="distributed", action="store_true", default=True, help="Rotate synthetic X-Forwarded-For headers (does not create separate network sources)")
    parser.add_argument("--single-source", dest="distributed", action="store_false", help="Do not rotate X-Forwarded-For headers")
    parser.add_argument("--no-auth", action="store_true", help="Disable Keycloak token authentication (ddos)")
    parser.add_argument("--level", choices=["amber", "orange", "red", "critical"], default="red", help="Target threat level simulation: 'amber'/'orange' (1-5 req/s blocked) or 'red'/'critical' (full flood >5 req/s blocked)")
    parser.add_argument("--rps", type=int, default=0, help="Target request dispatch rate per second (e.g. 15 for normal/green, 24 for light-attack/amber, 60 for flood/red; 0 = unthrottled flood)")
    parser.add_argument("--delay-ms", type=int, default=0, help="Optional inter-request sleep delay in milliseconds")
    parser.add_argument("--chaos-runs", type=int, default=30, help="Number of iterations for chaos testing")

    args = parser.parse_args()

    if not 1 <= args.concurrency <= 128:
        parser.error("--concurrency must be between 1 and 128")
    if not 1 <= args.chaos_runs <= 1000:
        parser.error("--chaos-runs must be between 1 and 1000")
    if not 1 <= args.orders <= 1000:
        parser.error("--orders must be between 1 and 1000")
    if not 1 <= args.duration <= 3600:
        parser.error("--duration must be between 1 and 3600 seconds")
    if not 1 <= args.workers <= 256:
        parser.error("--workers must be between 1 and 256")
    if not 0 <= args.rps <= 10000:
        parser.error("--rps must be between 0 and 10000")
    if not 0 <= args.delay_ms <= 60000:
        parser.error("--delay-ms must be between 0 and 60000")

    gw = args.router_url.replace("://localhost:", "://127.0.0.1:").replace("://localhost", "://127.0.0.1")
    frontend = args.frontend_url.replace("://localhost:", "://127.0.0.1:").replace("://localhost", "://127.0.0.1")
    ddos_edge = args.ddos_url.replace("://localhost:", "://127.0.0.1:").replace("://localhost", "://127.0.0.1")
    kc = args.keycloak.replace("://localhost:", "://127.0.0.1:").replace("://localhost", "://127.0.0.1")

    if args.scenario in ("traffic", "all"):
        TrafficSimulator(gw, kc, frontend_url=frontend, orders=args.orders, concurrency=args.concurrency, continuous=args.continuous).run()

    if args.scenario in ("ddos", "all"):
        target_rps = args.rps
        target_workers = args.workers
        target_delay = args.delay_ms

        if target_rps == 0 and args.level in ("amber", "orange"):
            # Amber preset: 24 req/s dispatch rate (exceeds 20 req/s limit by ~4 req/s to naturally sit in Grafana's 1-5/s amber range)
            target_rps = 24

        GraphQLFloodProbe(
            ddos_edge,
            kc,
            duration=args.duration,
            distributed=args.distributed,
            no_auth=args.no_auth,
            workers=target_workers,
            delay_ms=target_delay,
            target_rps=target_rps,
        ).run()

    if args.scenario in ("chaos", "all"):
        ChaosTester(gw, kc, runs=args.chaos_runs, concurrency=args.concurrency).run()

if __name__ == "__main__":
    main()
