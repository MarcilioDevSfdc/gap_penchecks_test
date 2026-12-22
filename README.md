# Penchecks: Orders Webhook Integration

Salesforce take-home challenge. An external Orders system sends `order.<status>` events to Salesforce by HTTP POST. Salesforce verifies each event, logs it, flags duplicates inside one request, and then creates or updates the account and order.

## Questions I would have asked

Questions I would have raised with the product owner or the API team before building the integration, and the assumption I made for each one so I could keep moving.

### 1. Do the order events include the order lines?

**Question:** The event payload does not carry the order lines. Is that intentional?

**Assumption:** Yes. The event only tells us that an order changed status, so to process a subscription event I need to call the Orders API to get the order and its lines.

### 2. Is the API updated at the moment the event is sent?

**Question:** When the sender publishes an event, is the order already updated in the API?

**Assumption:** Yes, it is. My concern is that the API could lag slightly behind the event, so a call made right after the event might return an older status than the event reports.

### 3. Does an authentication failure suspend the subscription?

**Question:** If our endpoint rejects a delivery because of a signature or authentication problem, does the sender count it as a failed delivery and eventually suspend the subscription?

**Assumption:** This is mainly a question about alerting. Because a rejected delivery can lead to a suspended subscription, someone needs to be told when it happens. I built an email alert that is sent whenever the webhook rejects a callout with an invalid or missing signature.

### 4. Does an event tell us whether an order or account is being created or updated?

**Question:** The event types are only `order.<status>`. Is there any way to know if the event refers to a new record or an existing one?

**Assumption:** The event cannot tell us, so Salesforce decides:

- If the account or order does **not** exist in Salesforce, I fetch it from the API and create it.
- If the order already exists, I only update its status and do not touch any other field.

### 5. Is the `subscriptionId` the same in every case?

**Question:** Should every event carry the same `subscriptionId`?

**Assumption:** I assume the `subscriptionId` in the test data is just a sample value and not a real one, so I store it for traceability but do not rely on it.

### 6. Endpoint exposure: public Site or authenticated Apex REST?

**Question:** Should the webhook endpoint be public, through a Salesforce Site, or authenticated, through an Apex REST endpoint that needs a Salesforce login?

**Decision:** I chose a **public Site endpoint** protected by the `Orders-Signature` header (an HMAC-SHA256 of the raw request body).

**Why:**

- We do not control the system that sends the events. According to the spec, it can only send a signature header, so it cannot go through an OAuth login.
- If we controlled both sides, I would prefer an authenticated endpoint with a External Client App. That allows tighter restrictions on the connection, such as OAuth scopes, IP ranges and a dedicated integration user.
- Since that is not possible here, a public Site with a header-based signature check is an acceptable choice.

**How the risk is reduced:**

- The signature is checked on the raw body before anything is saved. A request with a missing or wrong signature gets a 401, saves nothing, and sends an alert email.
- The site guest user can only run the webhook and mock Apex classes, through the `Orders_Webhook_Guest` permission set.
- The signature only proves that the caller knows the shared secret, not who the caller is. I did not add IP filtering or rate limiting.

### Not covered in this version

- **Error logging:** A dedicated log object, or an app such as Nebula Logger, could be used to store errors. For now, errors are kept on the event record itself.
- **Participant Ref:** It looks like a separate entity (a participant). I did not model it as part of this development.
- **Sharing settings:** I did not consider sharing settings for this test.
- **Mock settings:** I use the salesforce as a mock to make it easier.

## How it works

1. The external system POSTs an event to a Salesforce Site. `SubscriptionAPI` checks the `Orders-Signature` header, which must equal `hex(HMAC_SHA256("orders-takehome-2026", raw_body))`.
   - **Invalid or missing signature:** the request is rejected with a 401, nothing is saved, and an alert email is sent to the address in `Alert_Email__c`.
2. `SubscriptionService` saves each event in `External_Events__c` with `Processed__c = false`. An `event.id` repeated inside the same request is saved as processed, with a note in `Processing_Notes__c`. The same `event.id` arriving in a later request is processed again.
3. `SubscriptionQueueable` runs asynchronously. It checks the governor limits, then processes as many events as fit and chains another job for the rest.
   - **Order exists in Salesforce:** its status is moved forward only. An older event is skipped and noted.
   - **Order missing:** it is fetched from the Orders API and created with its lines (`External_Order_Item__c`).
   - **Account missing:** it is fetched from the Orders API and created first.
   - **API 429 or 5xx:** the event is retried with a delay, up to 3 attempts.
4. Real failures are written to `Error__c`. Normal outcomes (duplicate, stale status) go in `Processing_Notes__c`.

## What is in the project

| Area | Components |
|---|---|
| Objects | `External_Order__c`, `External_Order_Item__c`, `External_Events__c`, plus new fields on `Account` |
| Configuration | `Orders_Integration_Setting__mdt` (secret, alert email, API URL, retry limit), Remote Site `Orders_API` |
| Site | `Orders_Webhook` (path prefix `orders`) |
| Apex | `SubscriptionAPI`, `SubscriptionService`, `SubscriptionQueueable`, `OrdersApiClient`, `OrdersApiMock` (in-org stand-in for the Orders API), plus helpers and tests |
| App | Lightning app `Penchecks` with tabs for the three objects and Account |
| Access | Permission sets `Penchecks_Access` (users) and `Orders_Webhook_Guest` (site guest user) |

## Setup

```
sf project deploy start -o <org-alias>
scripts/setup-org.sh <org-alias>      # deploys and assigns the permission sets
```

Then:

1. Open Custom Metadata Types, Orders Integration Setting, Manage Records, **Default**. Set **Alert Email**.
2. Update `Api_Base_Url__c` and the Remote Site `Orders_API` if you deploy to a different org, because they hold this org's site domain.
3. Turn on Setup, Deliverability, **All email**, so the alert email can be sent.

The webhook URL has this form:

```
https://<site-domain>/orders/services/apexrest/subscription
```

## Try it

Requires Node 18 or newer.

```
# Sample sequence from the spec (includes a repeated event and an out-of-order event)
node scripts/simulate/simulate-events.mjs --url <webhook-url>

# Events that end with an error
node scripts/simulate/simulate-events.mjs --url <webhook-url> --file scripts/simulate/error-events.json

# Wrong signature: every request returns 401 and an alert email is sent
node scripts/simulate/simulate-events.mjs --url <webhook-url> --bad-signature
```

### See the result in the Penchecks app

After the events are sent, wait a few seconds for the background job to finish. Then open the **Penchecks** app (App Launcher, search for "Penchecks") and use its tabs:

- **External Events:** one record per delivery. Check `Processed`, `Processing Notes` (duplicates and skipped events) and `Error` (real failures).
- **External Orders:** the orders created from the Orders API, with their status. Open an order to see its External Order Items.
- **Accounts:** the account created from the API, with its External Id, Friendly Id and Status.

Expected end state for the sample sequence: `ord_77d1e9` is `sent`, `ord_52ab10` is `cleared`, and `evt_001` appears twice, because each event is sent in its own request. Both are processed, and the second one is only a "Skipped: stale status" note, since the status did not change.

You can also check the same data from the command line:

```
sf data query -o <org-alias> -f scripts/soql/events.soql
sf data query -o <org-alias> -f scripts/soql/end-state.soql
```

## Tests

```
sf apex run test -o <org-alias> --code-coverage --result-format human --wait 20
```
