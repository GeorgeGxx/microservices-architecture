import { getValidAccessToken } from './keycloak';

async function createHeaders(token?: string, json = false): Promise<Record<string, string>> {
  const headers: Record<string, string> = {};
  if (json) headers['Content-Type'] = 'application/json';

  const accessToken = await getValidAccessToken(token);
  if (accessToken) headers['Authorization'] = `Bearer ${accessToken}`;
  return headers;
}

export interface CreateProductPayload {
  sku: string;
  name: string;
  description?: string;
  price: number;
  status: boolean;
  imageUrl?: string;
  category?: string;
  rating?: number;
  reviewCount?: number;
  isBestSeller?: boolean;
}

export interface InventoryPayload {
  sku: string;
  quantity: number;
}

export function extractApiErrorMessage(errorText: string, status: number, defaultPrefix: string): string {
  try {
    const parsed = JSON.parse(errorText);
    if (parsed.fields && typeof parsed.fields === 'object') {
      const fieldList = Object.entries(parsed.fields)
        .map(([k, v]) => `${k}: ${v}`)
        .join(', ');
      if (fieldList) return fieldList;
    }
    if (parsed.detail) {
      if (typeof parsed.detail === 'object') {
        const detailList = Object.entries(parsed.detail)
          .map(([k, v]) => `${k}: ${v}`)
          .join(', ');
        if (detailList) return detailList;
      }
      return String(parsed.detail);
    }
    if (parsed.message) return parsed.message;
    if (parsed.error) return parsed.error;
    return JSON.stringify(parsed);
  } catch {
    return errorText || `${defaultPrefix} [HTTP ${status}]`;
  }
}

export async function createProduct(payload: CreateProductPayload, token?: string): Promise<void> {
  const headers = await createHeaders(token, true);

  const res = await fetch('/api/product', {
    method: 'POST',
    headers,
    body: JSON.stringify(payload),
  });

  if (!res.ok) {
    const errorText = await res.text();
    throw new Error(extractApiErrorMessage(errorText, res.status, 'Failed to create product'));
  }
}

export async function updateProduct(id: string | number, payload: CreateProductPayload, token?: string): Promise<void> {
  const headers = await createHeaders(token, true);

  const res = await fetch(`/api/product/${id}`, {
    method: 'PUT',
    headers,
    body: JSON.stringify(payload),
  });

  if (!res.ok) {
    const errorText = await res.text();
    throw new Error(extractApiErrorMessage(errorText, res.status, 'Failed to update product'));
  }
}

export async function deleteProduct(id: string | number, token?: string): Promise<void> {
  const headers = await createHeaders(token);

  const res = await fetch(`/api/product/${id}`, {
    method: 'DELETE',
    headers,
  });

  if (!res.ok) {
    const errorText = await res.text();
    throw new Error(extractApiErrorMessage(errorText, res.status, 'Failed to delete product'));
  }
}

export async function saveOrUpdateStock(payload: InventoryPayload, token?: string): Promise<void> {
  const headers = await createHeaders(token, true);

  const res = await fetch('/api/inventory', {
    method: 'POST',
    headers,
    body: JSON.stringify(payload),
  });

  if (!res.ok) {
    const errorText = await res.text();
    throw new Error(extractApiErrorMessage(errorText, res.status, 'Failed to update inventory'));
  }
}

export async function updateStockQuantity(sku: string, quantity: number, token?: string): Promise<void> {
  const headers = await createHeaders(token);

  const res = await fetch(`/api/inventory/${encodeURIComponent(sku)}?quantity=${Math.max(0, quantity)}`, {
    method: 'PUT',
    headers,
  });

  if (!res.ok) {
    const errorText = await res.text();
    throw new Error(extractApiErrorMessage(errorText, res.status, 'Failed to adjust stock'));
  }
}

export interface InventoryDetailResponse {
  id?: number;
  sku: string;
  quantity: number;
  isInStock?: boolean;
}

export async function fetchInventoryBySku(sku: string, token?: string): Promise<InventoryDetailResponse | null> {
  const headers = await createHeaders(token);
  const res = await fetch(`/api/inventory/detail/${encodeURIComponent(sku)}`, {
    headers,
  });
  if (res.status === 404) return null;
  if (!res.ok) {
    const errorText = await res.text();
    throw new Error(extractApiErrorMessage(errorText, res.status, 'Failed to fetch inventory detail'));
  }
  return res.json();
}

export interface FunnelTelemetryPayload {
  eventType: string;
  sku?: string;
  category?: string;
  step?: string;
  orderNumber?: string;
}

let fallbackTelemetrySessionId: string | undefined;

function getOrCreateTelemetrySessionId(): string {
  try {
    const key = 'novashop_telemetry_session_id';
    let sessionId = globalThis.sessionStorage?.getItem(key);
    if (!sessionId) {
      sessionId = `sess-${globalThis.crypto?.randomUUID?.() ?? Date.now().toString(36)}`;
      globalThis.sessionStorage?.setItem(key, sessionId);
    }
    return sessionId;
  } catch {
    fallbackTelemetrySessionId ??= `sess-fallback-${globalThis.crypto?.randomUUID?.() ?? Date.now().toString(36)}`;
    return fallbackTelemetrySessionId;
  }
}

export async function recordFunnelTelemetry(payload: FunnelTelemetryPayload): Promise<void> {
  try {
    // Analytics events are anonymous; do not let an unrelated Keycloak token
    // refresh failure prevent a successful add-to-cart action from being recorded.
    const headers = { 'Content-Type': 'application/json' };
    const analyticsPayload = {
      event_type: payload.eventType,
      category: payload.category || 'General',
      step: payload.step,
      session_id: getOrCreateTelemetrySessionId(),
      metadata: {
        source: 'storefront',
        ...(payload.sku ? { sku: payload.sku } : {}),
        ...(payload.orderNumber ? { order_number: payload.orderNumber } : {}),
      },
    };

    const requests: Array<{ endpoint: string; body: Record<string, unknown> }> = [
      // Keep this storefront-facing route free of common ad-blocker analytics patterns.
      { endpoint: '/api/funnel', body: analyticsPayload },
    ];
    if (payload.eventType !== 'PURCHASE_COMPLETED') {
      requests.push({
        endpoint: '/api/order/funnel',
        body: {
          eventType: payload.eventType,
          sku: payload.sku,
          category: payload.category,
          step: payload.step,
        },
      });
    }

    const outcomes = await Promise.allSettled(
      requests.map(async ({ endpoint, body }) => {
        const response = await fetch(endpoint, {
          method: 'POST',
          headers,
          body: JSON.stringify(body),
        });
        if (!response.ok) throw new Error(`HTTP ${response.status}`);
      })
    );
    outcomes.forEach((outcome, index) => {
      if (outcome.status === 'rejected') {
        console.warn(`Funnel telemetry request failed for ${requests[index].endpoint}`, outcome.reason);
      }
    });
  } catch {
    // Keep telemetry non-blocking so a reporting failure never interrupts cart or checkout actions.
    console.warn('Funnel telemetry could not be prepared or sent.');
  }
}

