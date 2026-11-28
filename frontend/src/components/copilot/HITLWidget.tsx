import React, { useState } from 'react';
import { AlertTriangle, CheckCircle, XCircle } from 'lucide-react';
import { getValidAccessToken } from '../../services/keycloak';

interface HITLWidgetProps {
  payload: {
    refund_ticket: string;
    order_id: string;
    amount: number;
    reason: string;
  };
  canResolve: boolean;
  onResolved: (ticketId: string, action: 'APPROVE' | 'REJECT') => void;
}

export const HITLWidget: React.FC<HITLWidgetProps> = ({ payload, canResolve, onResolved }) => {
  const [resolved, setResolved] = useState<string | null>(null);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);

  const handleAction = async (action: 'APPROVE' | 'REJECT') => {
    setErrorMsg(null);
    try {
      const token = await getValidAccessToken();
      const headers: Record<string, string> = { 'Content-Type': 'application/json' };
      if (token) {
        headers['Authorization'] = `Bearer ${token}`;
      }

      const res = await fetch('/api/ai/hitl/approve', {
        method: 'POST',
        headers,
        body: JSON.stringify({
          ticket_id: payload.refund_ticket,
          action: action,
          supervisor_notes: `Manual action via supervisor UI: ${action}`
        })
      });
      if (!res.ok) {
        throw new Error(`Supervisor authorization required (HTTP ${res.status})`);
      }
      setResolved(action);
      onResolved(payload.refund_ticket, action);
    } catch (e) {
      setErrorMsg(e instanceof Error ? e.message : 'Authorization failed');
    }
  };

  let reviewContent: React.ReactNode;
  if (resolved === 'APPROVE') {
    reviewContent = (
      <div className="flex items-center gap-2 text-xs font-medium py-1 px-2 rounded bg-slate-900 border border-slate-800">
        <span className="text-emerald-400 flex items-center gap-1">
          <CheckCircle className="h-3.5 w-3.5" /> Refund Approved by Store Supervisor
        </span>
      </div>
    );
  } else if (resolved === 'REJECT') {
    reviewContent = (
      <div className="flex items-center gap-2 text-xs font-medium py-1 px-2 rounded bg-slate-900 border border-slate-800">
        <span className="text-rose-400 flex items-center gap-1">
          <XCircle className="h-3.5 w-3.5" /> Refund Denied by Store Supervisor
        </span>
      </div>
    );
  } else if (canResolve) {
    reviewContent = (
      <div className="flex items-center gap-2">
        <button
          onClick={() => void handleAction('APPROVE')}
          className="flex items-center gap-1 px-3 py-1.5 rounded-lg bg-emerald-600 hover:bg-emerald-500 text-white text-xs font-semibold shadow-sm transition"
        >
          <CheckCircle className="h-3.5 w-3.5" />
          Authorize Refund
        </button>
        <button
          onClick={() => void handleAction('REJECT')}
          className="flex items-center gap-1 px-3 py-1.5 rounded-lg bg-slate-800 hover:bg-rose-950/80 hover:text-rose-300 border border-slate-700 text-slate-300 text-xs font-semibold transition"
        >
          <XCircle className="h-3.5 w-3.5" />
          Reject
        </button>
      </div>
    );
  } else {
    reviewContent = (
      <output className="text-xs text-amber-200" aria-live="polite">
        This request is awaiting review by a store administrator. Only an authorized administrator can approve or reject it.
      </output>
    );
  }
  return (
    <div className="mt-3 p-3.5 rounded-xl border border-amber-500/40 bg-amber-950/20 text-slate-200">
      <div className="flex items-center gap-2 mb-2 text-amber-400 font-semibold text-xs sm:text-sm">
        <AlertTriangle className="h-4 w-4 shrink-0" />
        <span>Human-in-the-Loop Gate (Amount &gt; $50)</span>
      </div>

      <div className="text-xs space-y-1 mb-3 bg-slate-900/60 dark:bg-slate-900/90 p-2 rounded-lg border border-slate-800 font-mono">
        <div><span className="text-slate-400">Ticket:</span> {payload.refund_ticket}</div>
        <div><span className="text-slate-400">Order ID:</span> {payload.order_id}</div>
        <div><span className="text-slate-400">Amount:</span> <span className="text-emerald-400 font-bold">${payload.amount?.toFixed(2)} USD</span></div>
        <div><span className="text-slate-400">Reason:</span> {payload.reason}</div>
      </div>

      {reviewContent}
      {errorMsg && (
        <div className="mt-2 text-[11px] text-rose-400 font-mono">
          {errorMsg}
        </div>
      )}
    </div>
  );
};
