# POS cash-session and idempotency safeguards

## Changes

- Adds nullable `pos_transactions.idempotency_key` with a unique partial index and a SHA-256 request-payload hash. Historical transactions remain unchanged. The database rejects reuse of the same key for a different branch, date, payment method, cart, or note.
- Disables the old five-argument POS RPC and introduces a six-argument version that requires a UUID idempotency key.
- A retry using the same key and exact canonical payload, by the same user and outlet, returns the existing transaction ID rather than inserting another transaction or consuming stock again. Reusing the key with different request data is rejected.
- Cash payments require an active outlet and an open cash session.
- Cash POS writes lock the open `cash_sessions` row with `FOR UPDATE`, the same row locked by `akbms_finish_cash_session`. This serializes a cash sale against cash closing: if POS wins, closing waits and includes the sale; if closing wins, the later POS request sees no open session and is rejected.
- Non-cash payment methods do not require a cash session.
- The POS page stores a pending idempotency key in sessionStorage against the exact transaction payload, so a retry in the same browser tab (including after reload) reuses the same key.

## Deployment

1. Schedule a coordinated release; do not apply the database migration while old POS pages are actively used.
2. Apply `supabase/migrations/20261213000200_pos_cash_session_idempotency.sql`.
3. Publish the updated `AKBMS_Modul_POS_Kasir.html` at the same time.
4. Reload all cashier devices so they use the six-argument RPC.
5. Ensure each outlet has a cash session opened before accepting cash payments. QRIS and marketplace payment methods remain available without an open cash session.

## Acceptance tests

- Cash POS without an open session is rejected and inventory remains unchanged.
- Cash POS with an open session is recorded and stock is deducted exactly once.
- QRIS / ShopeeFood / GrabFood / GoFood sales can be recorded without an open cash session.
- Repeating the same request with the same key returns the same transaction ID and does not create a second transaction or deduct stock twice.
- Reusing a key from a different user or outlet is rejected.
- A sale and cash close submitted concurrently serialize correctly: either the sale completes before closing and is included in the cash calculation, or closing completes first and the sale is rejected.
- An inactive outlet cannot accept a new POS transaction.
- A stock-shortage failure rolls back the transaction and every inventory movement.
- The old five-argument RPC is rejected; the six-argument RPC works only for authenticated users with branch POS permission.

## Rollback

Do not restore the old five-argument RPC without retaining the open-cash-session and duplicate-submit protections. If rollback is required, keep the new database guard and restore a compatible POS client before changing RPC privileges.


## Validation status

- Static JavaScript syntax and top-level SQL parsing checks pass in GitHub Actions.
- A disposable PostgreSQL 16 integration suite compiles the migration and tests exact retry behavior, payload mismatch rejection, cross-user key rejection, cash-session requirement, stock-shortage rollback, exactly-once stock deduction, and non-cash sales after cash close.
- The test suite uses a minimal schema; full Supabase staging tests and true multi-session POS-versus-cash-close concurrency tests remain pending.
- No production migration has been applied.


## Cash-session creation permissions

Cash sessions are created by the scheduled database job at 03:00 WIB with opening cash fixed at Rp0. The POS page does not create sessions directly. The migration therefore revokes authenticated direct INSERT on `cash_sessions` and removes the broad manager INSERT policy. This prevents a client from forging session status, opening/closing timestamps, actor IDs, counted cash, expected cash, or variance. The scheduled SECURITY DEFINER opener remains the trusted creation path; the POS transaction RPC only reads/locks the open session.
