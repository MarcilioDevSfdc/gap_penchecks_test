---
title: Orders API spec (v1) — Salesforce take-home attachment
created: 2026-10-20
updated: 2026-10-20
type: synthesis
status: candidate-facing attachment; paste or export as-is
tags: [hiring, salesforce]
---

# Orders API (mock external system) — v1

Orders is where accounts and orders are created and updated. In this exercise Salesforce only reads from it.

**Base URL:** `https://orders.example.test/v1` (fictional; mock it). **Auth:** `Authorization: Bearer <token>`; any non-empty token is accepted by the mock. **Content type:** JSON. **Rate limit (for design purposes):** 60 requests per minute; `429` with `Retry-After` seconds when exceeded.

## Endpoints

| Method and path | Returns | Notes |
|---|---|---|
| `GET /accounts/{accountId}` | one Account | `404` if unknown |
| `GET /accounts/{accountId}/orders` | the Account's orders, newest first | paged: `?page=1&pageSize=50`; `nextPage` is null at the end |
| `GET /orders/{orderId}` | one Order with its lines | `404` if unknown |

**Order statuses** (in order): `created`, `inProgress`, `waitingForParticipant`, `sent`, `cleared`, `returned`. `returned` can follow `sent` or `cleared`. Statuses never move backward otherwise.

## Account

```json
{
  "id": "acct_8f3c2a",
  "friendlyId": "AC-260914-017-2231",
  "name": "Northwind Plan Sponsor LLC",
  "status": "active",
  "updatedAt": "2026-10-12T14:03:11Z"
}
```

## Order

```json
{
  "id": "ord_77d1e9",
  "friendlyId": "OR-261001-017-2231",
  "accountId": "acct_8f3c2a",
  "participantRef": "p_4411",
  "status": "sent",
  "amount": { "value": "1250.00", "currency": "USD" },
  "lines": [
    { "id": "ol_1", "type": "rollover", "status": "sent", "amount": { "value": "1250.00", "currency": "USD" } }
  ],
  "createdAt": "2026-10-01T16:20:05Z",
  "updatedAt": "2026-10-12T14:03:11Z"
}
```

## Orders list

`GET /accounts/acct_8f3c2a/orders?page=1&pageSize=50`

```json
{
  "items": [
    { "id": "ord_77d1e9", "friendlyId": "OR-261001-017-2231", "accountId": "acct_8f3c2a", "status": "sent", "amount": { "value": "1250.00", "currency": "USD" }, "updatedAt": "2026-10-12T14:03:11Z" },
    { "id": "ord_52ab10", "friendlyId": "OR-260922-017-1187", "accountId": "acct_8f3c2a", "status": "cleared", "amount": { "value": "300.00", "currency": "USD" }, "updatedAt": "2026-10-09T09:41:27Z" }
  ],
  "page": 1,
  "pageSize": 50,
  "nextPage": null
}
```

## Events

Event types are `order.<status>`: `order.inProgress`, `order.waitingForParticipant`, `order.sent`, `order.cleared`, `order.returned`. Each is delivered by HTTP POST to your endpoint. Delivery is at-least-once and order of arrival is not guaranteed. The sender retries a failed delivery (non-2xx, or no response within 10 seconds) three times with backoff, then suspends the subscription.

**Headers**

```
Content-Type: application/json
Orders-Signature: <hex HMAC-SHA256 of the raw request body using the shared secret>
```

Shared secret for this exercise: `orders-takehome-2026` (a fixture, not a real credential).

**Body**

```json
{
  "subscriptionId": "sub_a1b2c3d4e5f67890abcdef12",
  "event": {
    "id": "evt_01JA7K3ZQ8M4R2N9X6P5T1W0VD",
    "type": "order.sent",
    "occurredAt": "2026-10-12T14:03:11Z",
    "version": "1.0"
  },
  "data": {
    "orderId": "ord_77d1e9",
    "orderFriendlyId": "OR-261001-017-2231",
    "accountId": "acct_8f3c2a",
    "accountFriendlyId": "AC-260914-017-2231"
  }
}
```

The new status is the event type. The payload does not carry the amount, the participant, the lines, the account name or the previous status. Whether to fetch those on each event, hold a copy, or neither is your design decision. `event.id` is unique per event and is repeated unchanged on a redelivery.

## Sample sequence for your simulation script

One account, two orders. Note the duplicate and the out-of-order arrival.

```json
[
  { "subscriptionId": "sub_a1b2c3d4e5f67890abcdef12", "event": { "id": "evt_001", "type": "order.inProgress", "occurredAt": "2026-10-10T10:00:00Z", "version": "1.0" }, "data": { "orderId": "ord_77d1e9", "orderFriendlyId": "OR-261001-017-2231", "accountId": "acct_8f3c2a", "accountFriendlyId": "AC-260914-017-2231" } },
  { "subscriptionId": "sub_a1b2c3d4e5f67890abcdef12", "event": { "id": "evt_002", "type": "order.waitingForParticipant", "occurredAt": "2026-10-11T10:00:00Z", "version": "1.0" }, "data": { "orderId": "ord_77d1e9", "orderFriendlyId": "OR-261001-017-2231", "accountId": "acct_8f3c2a", "accountFriendlyId": "AC-260914-017-2231" } },
  { "subscriptionId": "sub_a1b2c3d4e5f67890abcdef12", "event": { "id": "evt_001", "type": "order.inProgress", "occurredAt": "2026-10-10T10:00:00Z", "version": "1.0" }, "data": { "orderId": "ord_77d1e9", "orderFriendlyId": "OR-261001-017-2231", "accountId": "acct_8f3c2a", "accountFriendlyId": "AC-260914-017-2231" } },
  { "subscriptionId": "sub_a1b2c3d4e5f67890abcdef12", "event": { "id": "evt_004", "type": "order.sent", "occurredAt": "2026-10-12T14:03:11Z", "version": "1.0" }, "data": { "orderId": "ord_77d1e9", "orderFriendlyId": "OR-261001-017-2231", "accountId": "acct_8f3c2a", "accountFriendlyId": "AC-260914-017-2231" } },
  { "subscriptionId": "sub_a1b2c3d4e5f67890abcdef12", "event": { "id": "evt_003", "type": "order.cleared", "occurredAt": "2026-10-09T09:41:27Z", "version": "1.0" }, "data": { "orderId": "ord_52ab10", "orderFriendlyId": "OR-260922-017-1187", "accountId": "acct_8f3c2a", "accountFriendlyId": "AC-260914-017-2231" } }
]
```

Expected end state after all five: `ord_77d1e9` is `sent`, `ord_52ab10` is `cleared`, and `evt_001` was processed once.

## Computing the signature

For your simulation script, in any language:

```
Orders-Signature = hex( HMAC_SHA256( key = "orders-takehome-2026", message = raw_body_bytes ) )
```
