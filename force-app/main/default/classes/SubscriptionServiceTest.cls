@IsTest
private class SubscriptionServiceTest {
    private static List<External_Events__c> register(List<Map<String, Object>> events) {
        return SubscriptionService.registerEvents(JSON.serialize(events));
    }

    private static Map<String, Object> evt(String id, String type, String orderId, String occurredAt) {
        return OrdersTestDataFactory.eventMap(id, type, orderId, occurredAt);
    }

    private static External_Order__c order(String externalId) {
        return [
            SELECT Id, Status__c, Last_Event_Id__c, Account__r.External_Id__c, (SELECT External_Id__c FROM External_Order_Items__r)
            FROM External_Order__c
            WHERE External_Id__c = :externalId
        ];
    }

    // ---------------------------------------------------------------- registerEvents

    @IsTest
    static void registerSavesUnprocessedEventsAndEnqueuesJob() {
        Test.startTest();
        List<External_Events__c> saved = register(
            new List<Map<String, Object>>{ evt('evt_1', 'order.sent', 'ord_77d1e9', '2026-10-12T14:03:11Z') }
        );
        Assert.areEqual(1, Limits.getQueueableJobs());
        Test.setMock(HttpCalloutMock.class, OrdersTestDataFactory.standardMock());
        Test.stopTest();

        Assert.areEqual(1, saved.size());
        Assert.areEqual(Datetime.newInstanceGmt(2026, 10, 12, 14, 3, 11), saved[0].Occurred_At__c);
    }

    @IsTest
    static void sameEventIdInALaterRequestIsProcessedAgain() {
        OrdersTestDataFactory.existingOrder('ord_77d1e9', 'sent');
        External_Events__c earlier = OrdersTestDataFactory.eventRecord('evt_1', 'order.sent', 'ord_77d1e9', System.now());
        earlier.Processed__c = true;
        insert earlier;
        Test.setMock(HttpCalloutMock.class, new OrdersApiHttpCalloutMock());

        Test.startTest();
        List<External_Events__c> saved = register(
            new List<Map<String, Object>>{ evt('evt_1', 'order.sent', 'ord_77d1e9', '2026-10-12T14:03:11Z') }
        );
        Assert.isFalse(saved[0].Processed__c, 'Not a duplicate: it is saved to be processed');
        Assert.isNull(saved[0].Processing_Notes__c);
        Assert.areEqual(1, Limits.getQueueableJobs(), 'A job is enqueued for the new delivery');
        Test.stopTest();

        External_Events__c done = OrdersTestDataFactory.reload(saved[0].Id);
        Assert.isTrue(done.Processed__c, 'The second delivery was processed');
        Assert.isNull(done.Error__c);
        Assert.isFalse(
            [SELECT Processing_Notes__c FROM External_Events__c WHERE Id = :done.Id].Processing_Notes__c.startsWith('Duplicate'),
            'Same status as before, so it only becomes a stale-status note'
        );
        Assert.areEqual(2, [SELECT COUNT() FROM External_Events__c WHERE Event_Id__c = 'evt_1']);
    }

    @IsTest
    static void duplicateInsideTheSameRequestIsDetected() {
        Test.setMock(HttpCalloutMock.class, OrdersTestDataFactory.standardMock());
        List<External_Events__c> saved = register(
            new List<Map<String, Object>>{
                evt('evt_1', 'order.inProgress', 'ord_77d1e9', '2026-10-10T10:00:00Z'),
                evt('evt_1', 'order.inProgress', 'ord_77d1e9', '2026-10-10T10:00:00Z')
            }
        );

        Assert.isFalse(saved[0].Processed__c);
        Assert.isTrue(saved[1].Processed__c);
        Assert.isTrue(saved[1].Processing_Notes__c.startsWith('Duplicate event evt_1'));
    }

    @IsTest
    static void parseRejectsBadBodies() {
        for (String body : new List<String>{ '', '[]', '[1]', '{"event":{}}' }) {
            try {
                SubscriptionService.registerEvents(body);
                Assert.fail('Expected SubscriptionException for: ' + body);
            } catch (SubscriptionException e) {
                Assert.isNotNull(e.getMessage());
            }
        }
        try {
            SubscriptionService.registerEvents('{"event":{"id":"e1","occurredAt":"not-a-date"}}');
            Assert.fail('Expected SubscriptionException');
        } catch (SubscriptionException e) {
            Assert.isTrue(e.getMessage().contains('occurredAt'));
        }
    }

    // ---------------------------------------------------------------- processing

    @IsTest
    static void existingOrderMovesForward() {
        OrdersTestDataFactory.existingOrder('ord_77d1e9', 'inProgress');
        External_Events__c ev = OrdersTestDataFactory.eventRecord('evt_9', 'order.sent', 'ord_77d1e9', System.now());
        insert ev;
        OrdersApiHttpCalloutMock mock = new OrdersApiHttpCalloutMock();
        Test.setMock(HttpCalloutMock.class, mock);

        OrdersTestDataFactory.runQueueable(new List<Id>{ ev.Id });

        Assert.areEqual('sent', order('ord_77d1e9').Status__c);
        Assert.areEqual('evt_9', order('ord_77d1e9').Last_Event_Id__c);
        External_Events__c done = OrdersTestDataFactory.reload(ev.Id);
        Assert.isTrue(done.Processed__c);
        Assert.isNull(done.Error__c);
        Assert.isNotNull(done.External_Order__c);
        Assert.isNotNull(done.Account__c);
        Assert.areEqual(0, mock.requests.size(), 'Nothing to fetch when account and order exist');
    }

    @IsTest
    static void staleEventIsSkipped() {
        OrdersTestDataFactory.existingOrder('ord_77d1e9', 'cleared');
        External_Events__c ev = OrdersTestDataFactory.eventRecord('evt_9', 'order.inProgress', 'ord_77d1e9', System.now());
        insert ev;
        Test.setMock(HttpCalloutMock.class, new OrdersApiHttpCalloutMock());

        OrdersTestDataFactory.runQueueable(new List<Id>{ ev.Id });

        Assert.areEqual('cleared', order('ord_77d1e9').Status__c);
        External_Events__c done = OrdersTestDataFactory.reload(ev.Id);
        Assert.isTrue(done.Processed__c);
        Assert.areEqual('Skipped: stale status inProgress (current cleared)', done.Processing_Notes__c);
        Assert.isNull(done.Error__c, 'A skipped stale event is not an error');
    }

    @IsTest
    static void returnedFollowsSentButNotInProgress() {
        OrdersTestDataFactory.existingOrder('ord_77d1e9', 'sent');
        External_Order__c early = new External_Order__c(
            Name = 'early',
            External_Id__c = 'ord_early',
            Status__c = 'inProgress',
            Account__c = [SELECT Id FROM Account LIMIT 1].Id
        );
        insert early;
        External_Events__c ok = OrdersTestDataFactory.eventRecord('evt_r1', 'order.returned', 'ord_77d1e9', System.now());
        External_Events__c bad = OrdersTestDataFactory.eventRecord('evt_r2', 'order.returned', 'ord_early', System.now());
        insert new List<External_Events__c>{ ok, bad };
        Test.setMock(HttpCalloutMock.class, new OrdersApiHttpCalloutMock());

        OrdersTestDataFactory.runQueueable(OrdersTestDataFactory.ids(new List<SObject>{ ok, bad }));

        Assert.areEqual('returned', order('ord_77d1e9').Status__c);
        Assert.areEqual('inProgress', order('ord_early').Status__c);
        Assert.isTrue(OrdersTestDataFactory.reload(bad.Id).Processing_Notes__c.startsWith('Skipped'));
    }

    @IsTest
    static void missingAccountAndOrderAreCreatedFromTheApi() {
        External_Events__c ev = OrdersTestDataFactory.eventRecord('evt_1', 'order.inProgress', 'ord_77d1e9', System.now());
        insert ev;
        OrdersApiHttpCalloutMock mock = OrdersTestDataFactory.standardMock();
        Test.setMock(HttpCalloutMock.class, mock);

        OrdersTestDataFactory.runQueueable(new List<Id>{ ev.Id });

        Account account = [
            SELECT Name, Friendly_Id__c, Status__c, External_Updated_At__c
            FROM Account
            WHERE External_Id__c = 'acct_8f3c2a'
        ];
        Assert.areEqual('Northwind Plan Sponsor LLC', account.Name);
        Assert.areEqual('AC-260914-017-2231', account.Friendly_Id__c);
        Assert.areEqual('active', account.Status__c);

        External_Order__c created = order('ord_77d1e9');
        Assert.areEqual('sent', created.Status__c, 'API status wins over the older event');
        Assert.areEqual('acct_8f3c2a', created.Account__r.External_Id__c);
        Assert.areEqual(1, created.External_Order_Items__r.size());
        Assert.areEqual('ord_77d1e9:ol_1', created.External_Order_Items__r[0].External_Id__c);
        External_Order__c full = [
            SELECT Amount__c, Currency__c, Participant_Ref__c, External_Created_At__c, External_Updated_At__c
            FROM External_Order__c
        ];
        Assert.areEqual(1250.00, full.Amount__c);
        Assert.areEqual('USD', full.Currency__c);
        Assert.areEqual('p_4411', full.Participant_Ref__c);
        Assert.areEqual(Datetime.newInstanceGmt(2026, 10, 1, 16, 20, 5), full.External_Created_At__c);

        External_Events__c done = OrdersTestDataFactory.reload(ev.Id);
        Assert.isTrue(done.Processed__c);
        Assert.areEqual(account.Id, done.Account__c);
        Assert.areEqual(created.Id, done.External_Order__c);
        Assert.areEqual(2, mock.requests.size(), 'One account call and one order call');
    }

    @IsTest
    static void orderNotFoundIsAPermanentError() {
        External_Events__c ev = OrdersTestDataFactory.eventRecord('evt_1', 'order.sent', 'ord_ghost', System.now());
        insert ev;
        Test.setMock(
            HttpCalloutMock.class,
            new OrdersApiHttpCalloutMock()
                .add('/accounts/acct_8f3c2a', 200, OrdersTestDataFactory.accountJson('acct_8f3c2a', 'N'))
        );

        OrdersTestDataFactory.runQueueable(new List<Id>{ ev.Id });

        External_Events__c done = OrdersTestDataFactory.reload(ev.Id);
        Assert.isTrue(done.Processed__c);
        Assert.isTrue(done.Error__c.contains('HTTP 404'), done.Error__c);
        Assert.areEqual(0, [SELECT COUNT() FROM External_Order__c]);
    }

    @IsTest
    static void rateLimitKeepsEventForRetryWithDelay() {
        External_Events__c ev = OrdersTestDataFactory.eventRecord('evt_1', 'order.sent', 'ord_77d1e9', System.now());
        insert ev;
        Test.setMock(
            HttpCalloutMock.class,
            new OrdersApiHttpCalloutMock().add('/accounts/acct_8f3c2a', 429, '', new Map<String, String>{ 'Retry-After' => '150' })
        );

        OrdersTestDataFactory.runQueueable(new List<Id>{ ev.Id });

        External_Events__c retry = OrdersTestDataFactory.reload(ev.Id);
        Assert.isFalse(retry.Processed__c);
        Assert.areEqual(1, retry.Retry_Count__c);
        Assert.isTrue(retry.Error__c.startsWith('Retry 1/3'), retry.Error__c);
        Assert.areEqual(new List<Id>{ ev.Id }, SubscriptionQueueable.chainedIds);
        Assert.areEqual(3, SubscriptionQueueable.chainedDelayMinutes, '150s rounds up to 3 minutes');
    }

    @IsTest
    static void retriesStopAfterTheMaximum() {
        External_Events__c ev = OrdersTestDataFactory.eventRecord('evt_1', 'order.sent', 'ord_77d1e9', System.now());
        ev.Retry_Count__c = 2;
        insert ev;
        Test.setMock(HttpCalloutMock.class, new OrdersApiHttpCalloutMock().add('/accounts/acct_8f3c2a', 503, ''));

        OrdersTestDataFactory.runQueueable(new List<Id>{ ev.Id });

        External_Events__c done = OrdersTestDataFactory.reload(ev.Id);
        Assert.isTrue(done.Processed__c);
        Assert.areEqual(3, done.Retry_Count__c);
        Assert.isTrue(done.Error__c.startsWith('Gave up after 3 attempts'), done.Error__c);
        Assert.isNull(SubscriptionQueueable.chainedIds);
    }

    @IsTest
    static void timeoutIsRetryable() {
        External_Events__c ev = OrdersTestDataFactory.eventRecord('evt_1', 'order.sent', 'ord_77d1e9', System.now());
        insert ev;
        Test.setMock(HttpCalloutMock.class, new OrdersApiHttpCalloutMock().addTimeout('/accounts/acct_8f3c2a'));

        OrdersTestDataFactory.runQueueable(new List<Id>{ ev.Id });

        External_Events__c retry = OrdersTestDataFactory.reload(ev.Id);
        Assert.isFalse(retry.Processed__c);
        Assert.areEqual(1, SubscriptionQueueable.chainedDelayMinutes, 'No Retry-After: wait the 1 minute minimum');
    }

    @IsTest
    static void rateLimitStopsFurtherCallouts() {
        External_Events__c a = OrdersTestDataFactory.eventRecord('evt_a', 'order.sent', 'ord_77d1e9', System.now());
        External_Events__c b = OrdersTestDataFactory.eventRecord('evt_b', 'order.cleared', 'ord_52ab10', System.now());
        insert new List<External_Events__c>{ a, b };
        OrdersApiHttpCalloutMock mock = new OrdersApiHttpCalloutMock()
            .add('/accounts/acct_8f3c2a', 429, '', new Map<String, String>{ 'Retry-After' => '30' });
        Test.setMock(HttpCalloutMock.class, mock);

        OrdersTestDataFactory.runQueueable(OrdersTestDataFactory.ids(new List<SObject>{ a, b }));

        Assert.areEqual(1, mock.requests.size(), 'No more calls after the 429');
        Assert.areEqual(2, SubscriptionQueueable.chainedIds.size());
    }

    @IsTest
    static void unknownStatusAndMissingIdsAreClosedWithAnError() {
        External_Events__c unknown = OrdersTestDataFactory.eventRecord('evt_u', 'order.exploded', 'ord_77d1e9', System.now());
        External_Events__c noOrder = OrdersTestDataFactory.eventRecord('evt_n', 'order.sent', null, System.now());
        insert new List<External_Events__c>{ unknown, noOrder };
        Test.setMock(HttpCalloutMock.class, new OrdersApiHttpCalloutMock());

        OrdersTestDataFactory.runQueueable(OrdersTestDataFactory.ids(new List<SObject>{ unknown, noOrder }));

        Assert.areEqual('Unknown status exploded', OrdersTestDataFactory.reload(unknown.Id).Error__c);
        Assert.isTrue(OrdersTestDataFactory.reload(noOrder.Id).Processed__c);
        Assert.isTrue(OrdersTestDataFactory.reload(noOrder.Id).Error__c.startsWith('Missing'));
    }

    @IsTest
    static void sameEventIdFromTwoRequestsIsProcessedTwice() {
        External_Events__c first = OrdersTestDataFactory.eventRecord('evt_1', 'order.sent', 'ord_77d1e9', System.now());
        insert first;
        External_Events__c second = OrdersTestDataFactory.eventRecord('evt_1', 'order.sent', 'ord_77d1e9', System.now());
        insert second;
        Test.setMock(HttpCalloutMock.class, OrdersTestDataFactory.standardMock());

        OrdersTestDataFactory.runQueueable(OrdersTestDataFactory.ids(new List<SObject>{ first, second }));

        for (External_Events__c ev : [SELECT Processed__c, Processing_Notes__c FROM External_Events__c]) {
            Assert.isTrue(ev.Processed__c);
            Assert.isFalse(ev.Processing_Notes__c != null && ev.Processing_Notes__c.startsWith('Duplicate'));
        }
    }

    @IsTest
    static void dmlFailureIsWrittenToTheEvent() {
        External_Events__c ev = OrdersTestDataFactory.eventRecord('evt_1', 'order.sent', 'ord_77d1e9', System.now());
        insert ev;
        Test.setMock(
            HttpCalloutMock.class,
            new OrdersApiHttpCalloutMock()
                .add('/accounts/acct_8f3c2a', 200, OrdersTestDataFactory.accountJson('acct_8f3c2a', 'N'.repeat(300)))
                .add('/orders/ord_77d1e9', 200, OrdersTestDataFactory.orderJson('ord_77d1e9', 'acct_8f3c2a', 'sent'))
        );

        OrdersTestDataFactory.runQueueable(new List<Id>{ ev.Id });

        External_Events__c done = OrdersTestDataFactory.reload(ev.Id);
        Assert.isTrue(done.Processed__c);
        Assert.isTrue(done.Error__c.startsWith('DML error:'), done.Error__c);
    }

    @IsTest
    static void sampleSequenceEndsInTheExpectedState() {
        Test.setMock(HttpCalloutMock.class, OrdersTestDataFactory.standardMock());
        String a = 'ord_77d1e9';
        String b = 'ord_52ab10';

        Test.startTest();
        register(
            new List<Map<String, Object>>{
                evt('evt_001', 'order.inProgress', a, '2026-10-10T10:00:00Z'),
                evt('evt_002', 'order.waitingForParticipant', a, '2026-10-11T10:00:00Z'),
                evt('evt_001', 'order.inProgress', a, '2026-10-10T10:00:00Z'),
                evt('evt_004', 'order.sent', a, '2026-10-12T14:03:11Z'),
                evt('evt_003', 'order.cleared', b, '2026-10-09T09:41:27Z')
            }
        );
        Test.stopTest();

        Assert.areEqual('sent', order(a).Status__c);
        Assert.areEqual('cleared', order(b).Status__c);
        Assert.areEqual(1, [SELECT COUNT() FROM Account]);
        Assert.areEqual(5, [SELECT COUNT() FROM External_Events__c]);
        Assert.areEqual(5, [SELECT COUNT() FROM External_Events__c WHERE Processed__c = TRUE]);
        Integer duplicates = 0;
        Integer originals = 0;
        for (External_Events__c ev : [SELECT Processing_Notes__c FROM External_Events__c WHERE Event_Id__c = 'evt_001']) {
            if (ev.Processing_Notes__c != null && ev.Processing_Notes__c.startsWith('Duplicate')) {
                duplicates++;
            } else {
                originals++;
            }
        }
        Assert.areEqual(1, duplicates);
        Assert.areEqual(1, originals, 'evt_001 is processed once');
    }
}
