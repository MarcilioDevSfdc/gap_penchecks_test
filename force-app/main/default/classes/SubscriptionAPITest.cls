@IsTest
private class SubscriptionAPITest {
    private static final String SECRET = 'orders-takehome-2026';

    private static void useAlertEmail(String email) {
        OrdersIntegrationSettings.testSetting = new Orders_Integration_Setting__mdt(
            Webhook_Secret__c = SECRET,
            Alert_Email__c = email
        );
    }

    private static void post(String body, String signature) {
        RestRequest req = new RestRequest();
        req.requestURI = '/services/apexrest/subscription';
        req.httpMethod = 'POST';
        req.requestBody = Blob.valueOf(body);
        if (signature != null) {
            req.addHeader('Orders-Signature', signature);
        }
        RestContext.request = req;
        RestContext.response = new RestResponse();
        SubscriptionAPI.doPost();
    }

    private static String sign(String body) {
        return SubscriptionAPI.computeSignature(Blob.valueOf(body), SECRET);
    }

    @IsTest
    static void validSignatureSavesEventAndProcessesIt() {
        Test.setMock(HttpCalloutMock.class, OrdersTestDataFactory.standardMock());
        String body = OrdersTestDataFactory.eventBody('evt_001', 'order.inProgress', 'ord_77d1e9', '2026-10-10T10:00:00Z');

        Test.startTest();
        post(body, sign(body));
        Test.stopTest();

        Assert.areEqual(200, RestContext.response.statusCode);
        External_Events__c ev = [
            SELECT Event_Id__c, Subscription_Id__c, Event_Type__c, Data__c, Processed__c, External_Order__c, Account__c
            FROM External_Events__c
        ];
        Assert.areEqual('evt_001', ev.Event_Id__c);
        Assert.areEqual('sub_a1b2c3d4e5f67890abcdef12', ev.Subscription_Id__c);
        Assert.areEqual(body, ev.Data__c, 'The raw JSON is stored as received');
        Assert.isTrue(ev.Processed__c);
        Assert.isNotNull(ev.External_Order__c);
        Assert.areEqual(1, [SELECT COUNT() FROM External_Order__c WHERE Status__c = 'sent']);
    }

    @IsTest
    static void invalidSignatureIsRejectedAndAdminIsEmailed() {
        useAlertEmail('alerts@example.com');
        String body = OrdersTestDataFactory.eventBody('evt_001', 'order.sent', 'ord_77d1e9', '2026-10-10T10:00:00Z');

        Test.startTest();
        post(body, sign(body + 'tampered'));
        Integer emails = Limits.getEmailInvocations();
        Test.stopTest();

        Assert.areEqual(401, RestContext.response.statusCode);
        Assert.areEqual(1, emails, 'Alert email sent');
        Assert.areEqual(0, [SELECT COUNT() FROM External_Events__c]);
    }

    @IsTest
    static void missingSignatureIsRejected() {
        useAlertEmail('alerts@example.com');
        String body = OrdersTestDataFactory.eventBody('evt_001', 'order.sent', 'ord_77d1e9', '2026-10-10T10:00:00Z');

        post(body, null);

        Assert.areEqual(401, RestContext.response.statusCode);
        Assert.areEqual(0, [SELECT COUNT() FROM External_Events__c]);
        Assert.areEqual(1, Limits.getEmailInvocations());
    }

    @IsTest
    static void blankAlertEmailStillRejectsWithoutSendingMail() {
        useAlertEmail(null);

        post('{}', 'abc');

        Assert.areEqual(401, RestContext.response.statusCode);
        Assert.areEqual(0, Limits.getEmailInvocations());
    }

    @IsTest
    static void signatureComparisonIgnoresCase() {
        Blob body = Blob.valueOf('{"a":1}');
        String signature = SubscriptionAPI.computeSignature(body, SECRET);

        Assert.isTrue(SubscriptionAPI.isValidSignature(body, signature.toUpperCase(), SECRET));
        Assert.isFalse(SubscriptionAPI.isValidSignature(body, signature.substring(1), SECRET));
        Assert.isFalse(SubscriptionAPI.isValidSignature(body, '', SECRET));
    }

    @IsTest
    static void malformedJsonReturns400() {
        String body = '{not json';
        post(body, sign(body));

        Assert.areEqual(400, RestContext.response.statusCode);
        Assert.areEqual(0, [SELECT COUNT() FROM External_Events__c]);
    }

    @IsTest
    static void missingEventIdReturns400() {
        String body = '{"subscriptionId":"sub_1","event":{"type":"order.sent"},"data":{}}';
        post(body, sign(body));

        Assert.areEqual(400, RestContext.response.statusCode);
    }
}
