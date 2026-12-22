/**
 * registerEvents: parse the webhook body, save each event in External_Events__c, flag duplicates,
 *                 and enqueue SubscriptionQueueable for the new ones.
 * processEvents:  business rules run by the queueable (create account/order from the Orders API,
 *                 or move the order status forward).
 */
public without sharing class SubscriptionService {
    public class ProcessResult {
        public List<Id> retryIds = new List<Id>();
        public Integer retryAfterSeconds = 0;
    }

    /** Saves the events. Returns every event record that was inserted (same-request duplicates included). */
    public static List<External_Events__c> registerEvents(String rawBody) {
        List<SubscriptionPayload> payloads = SubscriptionPayload.parse(rawBody);

        List<External_Events__c> toInsert = new List<External_Events__c>();
        List<External_Events__c> fresh = new List<External_Events__c>();
        Set<String> seenInRequest = new Set<String>();
        for (SubscriptionPayload p : payloads) {
            External_Events__c ev = toRecord(p);
            // Only a repeat inside the same request is a duplicate. The same event id arriving in a
            // later callout is saved and processed like any other event.
            if (seenInRequest.contains(p.eventId)) {
                markNote(ev, 'Duplicate event ' + p.eventId + ': repeated in the same request');
            } else {
                seenInRequest.add(p.eventId);
                fresh.add(ev);
            }
            toInsert.add(ev);
        }
        insert toInsert;

        if (!fresh.isEmpty() && Limits.getQueueableJobs() < Limits.getLimitQueueableJobs()) {
            List<Id> freshIds = new List<Id>();
            for (External_Events__c ev : fresh) {
                freshIds.add(ev.Id);
            }
            System.enqueueJob(new SubscriptionQueueable(freshIds));
        }
        return toInsert;
    }

    public static List<External_Events__c> queryUnprocessed(List<Id> eventIds) {
        return [
            SELECT
                Id,
                Name,
                Event_Id__c,
                Event_Type__c,
                Occurred_At__c,
                Order_External_Id__c,
                Account_External_Id__c,
                Processed__c,
                Retry_Count__c,
                Error__c,
                Processing_Notes__c
            FROM External_Events__c
            WHERE Id IN :eventIds AND Processed__c = FALSE
            ORDER BY Occurred_At__c ASC NULLS LAST, CreatedDate ASC
        ];
    }

    /** Callouts first, DML last: Apex does not allow a callout after uncommitted DML. */
    public static ProcessResult processEvents(List<External_Events__c> events) {
        ProcessResult result = new ProcessResult();
        if (events == null || events.isEmpty()) {
            return result;
        }
        Integer maxRetries = OrdersIntegrationSettings.maxRetries();
        List<External_Events__c> work = dropInvalid(events);

        // ---- 1. Read what Salesforce already has ----
        Set<String> accountIds = new Set<String>();
        Set<String> orderIds = new Set<String>();
        for (External_Events__c ev : work) {
            accountIds.add(ev.Account_External_Id__c);
            orderIds.add(ev.Order_External_Id__c);
        }
        Map<String, Id> sfAccounts = new Map<String, Id>();
        for (Account a : [SELECT Id, External_Id__c FROM Account WHERE External_Id__c IN :accountIds]) {
            sfAccounts.put(a.External_Id__c, a.Id);
        }
        Map<String, Id> sfOrders = new Map<String, Id>();
        Map<String, Id> sfOrderAccounts = new Map<String, Id>();
        Map<String, String> currentStatus = new Map<String, String>();
        for (External_Order__c o : [
            SELECT Id, External_Id__c, Status__c, Account__c
            FROM External_Order__c
            WHERE External_Id__c IN :orderIds
        ]) {
            sfOrders.put(o.External_Id__c, o.Id);
            sfOrderAccounts.put(o.External_Id__c, o.Account__c);
            currentStatus.put(o.External_Id__c, o.Status__c);
        }

        // ---- 2. Callouts for what is missing ----
        Map<String, OrdersApiModels.AccountDto> fetchedAccounts = new Map<String, OrdersApiModels.AccountDto>();
        Map<String, OrdersApiModels.OrderDto> fetchedOrders = new Map<String, OrdersApiModels.OrderDto>();
        Map<String, OrdersApiException> accountErrors = new Map<String, OrdersApiException>();
        Map<String, OrdersApiException> orderErrors = new Map<String, OrdersApiException>();
        OrdersApiClient client = new OrdersApiClient();
        OrdersApiException halted = null;

        for (String accountId : accountIds) {
            if (sfAccounts.containsKey(accountId)) {
                continue;
            }
            if (halted != null) {
                accountErrors.put(accountId, halted);
                continue;
            }
            try {
                fetchedAccounts.put(accountId, client.getAccount(accountId));
            } catch (OrdersApiException e) {
                accountErrors.put(accountId, e);
                halted = e.statusCode == 429 ? e : null;
            }
        }
        for (String orderId : orderIds) {
            if (sfOrders.containsKey(orderId)) {
                continue;
            }
            if (halted != null) {
                orderErrors.put(orderId, halted);
                continue;
            }
            try {
                fetchedOrders.put(orderId, client.getOrder(orderId));
            } catch (OrdersApiException e) {
                orderErrors.put(orderId, e);
                halted = e.statusCode == 429 ? e : null;
            }
        }

        // ---- 3. Apply in memory, oldest event first ----
        Map<String, Account> accountsToUpsert = new Map<String, Account>();
        Map<String, External_Order__c> ordersToUpsert = new Map<String, External_Order__c>();
        Map<String, List<External_Order_Item__c>> itemsByOrder = new Map<String, List<External_Order_Item__c>>();
        List<External_Events__c> applied = new List<External_Events__c>();

        for (External_Events__c ev : work) {
            String acctId = ev.Account_External_Id__c;
            String orderId = ev.Order_External_Id__c;
            String newStatus = OrderStatus.fromEventType(ev.Event_Type__c);

            if (!sfAccounts.containsKey(acctId) && !accountsToUpsert.containsKey(acctId)) {
                if (accountErrors.containsKey(acctId)) {
                    fail(ev, accountErrors.get(acctId), maxRetries, result);
                    continue;
                }
                accountsToUpsert.put(acctId, buildAccount(fetchedAccounts.get(acctId)));
            }

            if (!currentStatus.containsKey(orderId)) {
                if (orderErrors.containsKey(orderId)) {
                    fail(ev, orderErrors.get(orderId), maxRetries, result);
                    continue;
                }
                OrdersApiModels.OrderDto dto = fetchedOrders.get(orderId);
                ordersToUpsert.put(orderId, buildOrder(dto, acctId));
                itemsByOrder.put(orderId, buildItems(dto));
                currentStatus.put(orderId, dto.status);
            }

            String current = currentStatus.get(orderId);
            ev.Error__c = null;
            if (OrderStatus.isForward(current, newStatus)) {
                External_Order__c order = ordersToUpsert.get(orderId);
                if (order == null) {
                    order = new External_Order__c(External_Id__c = orderId);
                    ordersToUpsert.put(orderId, order);
                }
                order.Status__c = newStatus;
                order.Last_Event_Id__c = ev.Event_Id__c;
                if (ev.Occurred_At__c != null) {
                    order.External_Updated_At__c = ev.Occurred_At__c;
                }
                currentStatus.put(orderId, newStatus);
            } else {
                ev.Processing_Notes__c = 'Skipped: stale status ' + newStatus + ' (current ' + current + ')';
            }
            applied.add(ev);
        }

        // ---- 4. DML. Row failures are written to the events, not thrown. ----
        Map<String, String> dmlErrors = new Map<String, String>();
        Map<String, Id> accountIdByExternal = sfAccounts.clone();
        Map<String, Id> orderIdByExternal = sfOrders.clone();

        List<String> accountKeys = new List<String>();
        List<Account> accountRecords = new List<Account>();
        for (String key : accountsToUpsert.keySet()) {
            accountKeys.add(key);
            accountRecords.add(accountsToUpsert.get(key));
        }
        if (!accountRecords.isEmpty()) {
            List<Database.UpsertResult> results = Database.upsert(accountRecords, Account.External_Id__c, false);
            collect(results, 'acct:', accountKeys, accountIdByExternal, dmlErrors);
        }

        List<String> orderKeys = new List<String>();
        List<External_Order__c> orderRecords = new List<External_Order__c>();
        for (String key : ordersToUpsert.keySet()) {
            orderKeys.add(key);
            orderRecords.add(ordersToUpsert.get(key));
        }
        if (!orderRecords.isEmpty()) {
            List<Database.UpsertResult> results = Database.upsert(orderRecords, External_Order__c.External_Id__c, false);
            collect(results, 'ord:', orderKeys, orderIdByExternal, dmlErrors);
        }

        List<String> itemOrderKeys = new List<String>();
        List<External_Order_Item__c> itemRecords = new List<External_Order_Item__c>();
        for (String key : itemsByOrder.keySet()) {
            for (External_Order_Item__c item : itemsByOrder.get(key)) {
                itemOrderKeys.add(key);
                itemRecords.add(item);
            }
        }
        if (!itemRecords.isEmpty()) {
            List<Database.UpsertResult> results = Database.upsert(itemRecords, External_Order_Item__c.External_Id__c, false);
            collect(results, 'ord:', itemOrderKeys, new Map<String, Id>(), dmlErrors);
        }

        for (External_Events__c ev : applied) {
            String error = dmlErrors.get('acct:' + ev.Account_External_Id__c);
            if (error == null) {
                error = dmlErrors.get('ord:' + ev.Order_External_Id__c);
            }
            ev.Account__c = accountIdByExternal.get(ev.Account_External_Id__c);
            ev.External_Order__c = orderIdByExternal.get(ev.Order_External_Id__c);
            markDone(ev, error == null ? null : 'DML error: ' + error);
        }

        Database.update(events, false);
        return result;
    }

    // ------------------------------------------------------------------ helpers

    /** Marks events that cannot be processed as done with an error. Returns the rest. */
    private static List<External_Events__c> dropInvalid(List<External_Events__c> events) {
        List<External_Events__c> work = new List<External_Events__c>();
        for (External_Events__c ev : events) {
            String status = OrderStatus.fromEventType(ev.Event_Type__c);
            if (String.isBlank(ev.Account_External_Id__c) || String.isBlank(ev.Order_External_Id__c)) {
                markDone(ev, 'Missing accountId or orderId in event data');
            } else if (!OrderStatus.isKnown(status)) {
                markDone(ev, 'Unknown status ' + status);
            } else {
                work.add(ev);
            }
        }
        return work;
    }

    private static External_Events__c toRecord(SubscriptionPayload p) {
        return new External_Events__c(
            Subscription_Id__c = p.subscriptionId,
            Event_Id__c = p.eventId,
            Event_Type__c = p.eventType,
            Occurred_At__c = p.occurredAt,
            Version__c = p.version,
            Order_External_Id__c = p.orderId,
            Account_External_Id__c = p.accountId,
            Data__c = p.rawJson.abbreviate(131072),
            Processed__c = false,
            Retry_Count__c = 0
        );
    }

    /** Normal outcome (duplicate, stale status): processed, with an explanation in Processing_Notes__c. */
    private static void markNote(External_Events__c ev, String note) {
        ev.Processed__c = true;
        ev.Processed_At__c = System.now();
        ev.Processing_Notes__c = note.abbreviate(32768);
    }

    /** Failure: processed, with the reason in Error__c. A null error means success and clears Error__c. */
    private static void markDone(External_Events__c ev, String error) {
        ev.Processed__c = true;
        ev.Processed_At__c = System.now();
        ev.Error__c = error == null ? null : error.abbreviate(32768);
    }

    private static void fail(External_Events__c ev, OrdersApiException ex, Integer maxRetries, ProcessResult result) {
        if (!ex.isRetryable) {
            markDone(ev, 'Orders API error: ' + ex.getMessage());
            return;
        }
        Integer attempts = (ev.Retry_Count__c == null ? 0 : ev.Retry_Count__c.intValue()) + 1;
        ev.Retry_Count__c = attempts;
        if (attempts >= maxRetries) {
            markDone(ev, 'Gave up after ' + attempts + ' attempts: ' + ex.getMessage());
            return;
        }
        ev.Error__c = ('Retry ' + attempts + '/' + maxRetries + ': ' + ex.getMessage()).abbreviate(32768);
        result.retryIds.add(ev.Id);
        result.retryAfterSeconds = Math.max(result.retryAfterSeconds, ex.retryAfterSeconds);
    }

    private static void collect(
        List<Database.UpsertResult> results,
        String prefix,
        List<String> keys,
        Map<String, Id> idsByKey,
        Map<String, String> dmlErrors
    ) {
        for (Integer i = 0; i < results.size(); i++) {
            Database.UpsertResult r = results[i];
            if (r.isSuccess()) {
                idsByKey.put(keys[i], r.getId());
            } else if (!dmlErrors.containsKey(prefix + keys[i])) {
                dmlErrors.put(prefix + keys[i], r.getErrors()[0].getMessage());
            }
        }
    }

    private static Account buildAccount(OrdersApiModels.AccountDto dto) {
        return new Account(
            External_Id__c = dto.id,
            Name = String.isBlank(dto.name) ? dto.id : dto.name,
            Friendly_Id__c = dto.friendlyId,
            Status__c = dto.status,
            External_Updated_At__c = dto.updatedAt
        );
    }

    private static External_Order__c buildOrder(OrdersApiModels.OrderDto dto, String accountExternalId) {
        String accountId = String.isBlank(dto.accountId) ? accountExternalId : dto.accountId;
        return new External_Order__c(
            External_Id__c = dto.id,
            Name = String.isBlank(dto.friendlyId) ? dto.id : dto.friendlyId,
            Friendly_Id__c = dto.friendlyId,
            Account__r = new Account(External_Id__c = accountId),
            External_Account_Id__c = accountId,
            Participant_Ref__c = dto.participantRef,
            Status__c = dto.status,
            Amount__c = dto.amount == null ? null : dto.amount.value,
            Currency__c = dto.amount == null ? null : dto.amount.currencyCode,
            External_Created_At__c = dto.createdAt,
            External_Updated_At__c = dto.updatedAt
        );
    }

    private static List<External_Order_Item__c> buildItems(OrdersApiModels.OrderDto dto) {
        List<External_Order_Item__c> items = new List<External_Order_Item__c>();
        for (OrdersApiModels.LineDto line : dto.lines) {
            items.add(
                new External_Order_Item__c(
                    External_Id__c = dto.id + ':' + line.id,
                    Name = line.id,
                    Line_Id__c = line.id,
                    External_Order__r = new External_Order__c(External_Id__c = dto.id),
                    Type__c = line.type,
                    Status__c = line.status,
                    Amount__c = line.amount == null ? null : line.amount.value,
                    Currency__c = line.amount == null ? null : line.amount.currencyCode,
                    External_Created_At__c = dto.createdAt,
                    External_Updated_At__c = dto.updatedAt
                )
            );
        }
        return items;
    }
}
