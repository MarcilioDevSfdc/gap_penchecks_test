@IsTest
private class SubscriptionQueueableTest {
    private static List<External_Events__c> insertEvents(Integer count) {
        List<External_Events__c> events = new List<External_Events__c>();
        for (Integer i = 0; i < count; i++) {
            events.add(
                OrdersTestDataFactory.eventRecord('evt_' + i, 'order.sent', 'ord_77d1e9', System.now().addSeconds(i))
            );
        }
        insert events;
        return events;
    }

    @IsTest
    static void eventsBeyondTheRunCapAreChainedToTheNextJob() {
        List<External_Events__c> events = insertEvents(5);
        SubscriptionQueueable.maxEventsPerRun = 3;
        Test.setMock(HttpCalloutMock.class, OrdersTestDataFactory.standardMock());

        OrdersTestDataFactory.runQueueable(OrdersTestDataFactory.ids(events));

        Assert.areEqual(3, [SELECT COUNT() FROM External_Events__c WHERE Processed__c = TRUE]);
        Assert.areEqual(2, SubscriptionQueueable.chainedIds.size());
        Assert.areEqual(0, SubscriptionQueueable.chainedDelayMinutes);
    }

    @IsTest
    static void nothingIsProcessedWhenLimitsHaveNoHeadroom() {
        List<External_Events__c> events = insertEvents(3);
        SubscriptionQueueable.usageThreshold = 0;
        Test.setMock(HttpCalloutMock.class, OrdersTestDataFactory.standardMock());

        OrdersTestDataFactory.runQueueable(OrdersTestDataFactory.ids(events));

        Assert.areEqual(0, [SELECT COUNT() FROM External_Events__c WHERE Processed__c = TRUE]);
        Assert.areEqual(3, SubscriptionQueueable.chainedIds.size());
    }

    @IsTest
    static void calloutBudgetLimitsTheSlice() {
        List<External_Events__c> events = insertEvents(4);
        // 100 callouts - 95 buffer = 5 callouts = 2 events (2 callouts each).
        SubscriptionQueueable.calloutBuffer = 95;
        Test.setMock(HttpCalloutMock.class, OrdersTestDataFactory.standardMock());

        OrdersTestDataFactory.runQueueable(OrdersTestDataFactory.ids(events));

        Assert.areEqual(2, [SELECT COUNT() FROM External_Events__c WHERE Processed__c = TRUE]);
        Assert.areEqual(2, SubscriptionQueueable.chainedIds.size());
    }

    @IsTest
    static void alreadyProcessedEventsAreIgnored() {
        List<External_Events__c> events = insertEvents(1);
        events[0].Processed__c = true;
        update events;
        OrdersApiHttpCalloutMock mock = OrdersTestDataFactory.standardMock();
        Test.setMock(HttpCalloutMock.class, mock);

        OrdersTestDataFactory.runQueueable(OrdersTestDataFactory.ids(events));

        Assert.areEqual(0, mock.requests.size());
        Assert.isNull(SubscriptionQueueable.chainedIds);
    }

    @IsTest
    static void headroomIsAvailableInAFreshTransaction() {
        Assert.isTrue(SubscriptionQueueable.hasHeadroom());
    }
}
